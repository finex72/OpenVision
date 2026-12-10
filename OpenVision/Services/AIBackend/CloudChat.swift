// OpenVision - CloudChat.swift
// Conversation plumbing shared by the cloud chat backends (OpenAI, Grok): the system prompt, the
// tool set, tool execution, and the Chat Completions tool-calling loop.
//
// Each backend only supplies where to send a request and how to authenticate it (`send`), so a
// new OpenAI-compatible provider gets history, photos, document focus, web search and the native
// productivity tools for free.

import Foundation

@MainActor
enum CloudChat {

    /// Runs the Chat Completions loop for one user turn and returns the spoken reply. `send`
    /// performs a single POST of the given JSON body and returns the raw response.
    ///
    /// The defaults are for a plain model (OpenAI, Grok): OpenVision's prompt and tools, and a
    /// 400-token cap. An agent that runs its own tools (Hermes) passes its own `system` prompt,
    /// `offerTools: false` and `maxTokens: nil`, so the agent isn't cut off mid-task.
    static func chatCompletionsReply(
        text: String,
        imageData: Data?,
        model: String,
        label: String,
        system: String? = nil,
        offerTools: Bool = true,
        maxTokens: Int? = 400,
        stream: ((Data) async throws -> (URLSession.AsyncBytes, URLResponse))? = nil,
        onPartial: ((String) -> Void)? = nil,
        send: (Data) async throws -> (Data, URLResponse)
    ) async throws -> String {
        // Build the user content: plain string for text-only, or the multimodal array with an
        // image_url data URL when a photo is attached.
        let userContent: Any
        if let imageData {
            let dataURL = "data:image/jpeg;base64,\(imageData.base64EncodedString())"
            userContent = [
                ["type": "text", "text": text.isEmpty ? "Was siehst du?" : text],
                ["type": "image_url", "image_url": ["url": dataURL]]
            ]
        } else {
            userContent = text
        }

        var messages: [[String: Any]] = []
        let system = system ?? systemPrompt()
        if !system.isEmpty {
            messages.append(["role": "system", "content": system])
        }
        // Document-focus mode: while the user is working with a document, its most relevant
        // excerpts ride along on EVERY request — deterministic grounding, no tool-call judgment.
        if let docContext = DocumentFocus.shared.contextForQuery(text) {
            messages.append(["role": "system", "content": docContext])
        }
        // Prior turns so follow-up questions work ("what's its population?").
        for turn in ConversationContext.shared.turns {
            messages.append(["role": turn.role, "content": turn.content])
        }
        messages.append(["role": "user", "content": userContent])

        let tools = toolSpecs()

        let maxIterations = 4
        // Text already streamed in earlier rounds (spoken before a tool ran), so `onPartial` always
        // gets one growing string and the reply returned at the end is that same text.
        var carry = ""
        for _ in 0..<maxIterations {
            var body: [String: Any] = [
                "model": model,
                "messages": messages,
            ]
            if offerTools { body["tools"] = tools }
            if let maxTokens { body["max_tokens"] = maxTokens }

            if let stream {
                let acc = try await streamRound(body: body, label: label, open: stream) { text in
                    onPartial?(carry + text)
                }
                if !acc.toolCalls.isEmpty {
                    if !acc.content.isEmpty { carry += acc.content + " " }
                    messages.append(acc.assistantMessage)
                    for call in acc.toolCalls {
                        let result = await runTool(call.name, arguments: call.arguments)
                        messages.append(["role": "tool", "tool_call_id": call.id, "content": result])
                    }
                    continue
                }
                let reply = (carry + acc.content).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !reply.isEmpty else { throw CloudChatError.emptyReply(label) }
                return reply
            }

            let (data, response) = try await send(try JSONSerialization.data(withJSONObject: body))
            guard let http = response as? HTTPURLResponse else { throw CloudChatError.noResponse(label) }
            guard (200...299).contains(http.statusCode) else {
                let detail = errorMessage(from: data) ?? "HTTP \(http.statusCode)"
                NSLog("[%@] request failed: %@", label, detail)
                throw CloudChatError.api(label, detail)
            }
            guard let message = firstMessage(from: data) else { throw CloudChatError.emptyReply(label) }

            // Tool calls → execute (web_search or a native tool), feed results back, loop.
            if let toolCalls = message["tool_calls"] as? [[String: Any]], !toolCalls.isEmpty {
                messages.append(message)   // the assistant turn carrying tool_calls
                for call in toolCalls {
                    let id = call["id"] as? String ?? ""
                    let fn = call["function"] as? [String: Any]
                    let toolName = fn?["name"] as? String ?? ""
                    let result = await runTool(toolName, arguments: fn?["arguments"] as? String)
                    messages.append(["role": "tool", "tool_call_id": id, "content": result])
                }
                continue
            }

            // No tool call → final spoken answer.
            guard let reply = (message["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !reply.isEmpty else {
                throw CloudChatError.emptyReply(label)
            }
            return reply
        }
        throw CloudChatError.api(label, "search loop didn't converge")
    }

    // MARK: - Streaming (SSE)

    /// One streamed Chat Completions round: `data:` lines in the OpenAI format, `[DONE]` at the end,
    /// tool calls in the last chunk. `onText` gets this round's text so far, after every chunk.
    /// A server that ignores `stream: true` and answers with plain JSON is handled too.
    /// Cancelling the surrounding Task ends the request (Stopp) and throws CancellationError.
    private static func streamRound(
        body: [String: Any],
        label: String,
        open: (Data) async throws -> (URLSession.AsyncBytes, URLResponse),
        onText: (String) -> Void
    ) async throws -> ChatStreamAccumulator {
        var body = body
        body["stream"] = true
        let (bytes, response) = try await open(try JSONSerialization.data(withJSONObject: body))
        guard let http = response as? HTTPURLResponse else { throw CloudChatError.noResponse(label) }
        guard (200...299).contains(http.statusCode) else {
            var data = Data()
            for try await b in bytes { data.append(b) }
            let detail = errorMessage(from: data) ?? "HTTP \(http.statusCode)"
            NSLog("[%@] request failed: %@", label, detail)
            throw CloudChatError.api(label, detail)
        }

        var acc = ChatStreamAccumulator()
        let type = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if !type.contains("text/event-stream") {
            var data = Data()
            for try await b in bytes { data.append(b) }
            guard let message = firstMessage(from: data) else { throw CloudChatError.emptyReply(label) }
            acc.apply(message)
            if !acc.content.isEmpty { onText(acc.content) }
            return acc
        }

        do {
            for try await line in bytes.lines {
                try Task.checkCancellation()
                if acc.ingest(line: line) { onText(acc.content) }
                if acc.finished { break }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            // A dropped connection after part of the answer was already spoken: keep what we have
            // instead of failing (and instead of re-asking, which would be spoken twice).
            if acc.content.isEmpty || !acc.toolCalls.isEmpty { throw error }
            NSLog("[%@] stream ended early (%@) — using partial reply", label, "\(error)")
        }
        if let err = acc.errorText, acc.content.isEmpty, acc.toolCalls.isEmpty { throw CloudChatError.api(label, err) }
        return acc
    }

    // MARK: - Prompt

    static func systemPrompt() -> String {
        // Keep replies short — they're spoken aloud. Append the user's custom instructions.
        let today = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withInternetDateTime])
        var parts = ["You are OpenVision, a helpful voice assistant for smart glasses. Answer conversationally and briefly (1-3 short sentences) since your reply is spoken aloud. If the user asks about current or real-time information, or anything you're not certain of, call the web_search tool and answer from its results — never say you can't access real-time data.",
                     "You can also handle productivity hands-free by calling the matching tool: set_timer, start_pomodoro, create_reminder, calendar (read/add events), note (save/search notes auto-tagged with place and time), copy_to_clipboard, search_docs (search the user's imported manuals/recipes/guides — use it whenever they ask about their documents, and answer only from what it returns), and meetings (the user's recorded meeting notes — use it for questions about their meetings, decisions or action items). For a specific time of day (e.g. '6pm', '9:30am') pass the tool's hour (24-hour) and minute, plus day_offset (0=today, 1=tomorrow) — let the tool do the date math. Use minutes_from_now only for 'in N minutes'. The current time is \(today).",
                     "After a tool runs, briefly confirm what you did in one sentence."]
        let custom = SettingsManager.shared.settings.userPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty { parts.append(custom) }
        return parts.joined(separator: "\n\n")
    }

    // MARK: - Tools

    /// Agentic web search + on-device productivity tools (timers, reminders, calendar, notes,
    /// clipboard…), in Chat Completions format.
    static func toolSpecs() -> [[String: Any]] {
        // Agentic web-search tool: the model calls it for current info, we run it, feed the result
        // back, and it can refine or answer — an iterative loop (OpenGlasses' cloud pattern).
        let webSearchTool: [String: Any] = [
            "type": "function",
            "function": [
                "name": "web_search",
                "description": "Search the web for current, real-time information — news, weather, prices, sports scores, recent events, or anything you're not certain of. Use it whenever the user asks about something current.",
                "parameters": [
                    "type": "object",
                    "properties": ["query": ["type": "string", "description": "The search query"]],
                    "required": ["query"]
                ]
            ]
        ]
        return [webSearchTool] + NativeToolRegistry.shared.openAISpecs
    }

    /// Execute one tool call (web_search or a native tool) and return its result text.
    static func runTool(_ toolName: String, arguments: String?) async -> String {
        let args = (try? JSONSerialization.jsonObject(with: Data((arguments ?? "{}").utf8))) as? [String: Any] ?? [:]
        if toolName == "web_search" {
            let query = (args["query"] as? String) ?? ""
            NSLog("[CloudChat] web_search: \"%@\"", query)
            let r = await WebSearchService.search(query)
            return r.isEmpty ? "No results found for \"\(query)\"." : r
        }
        NSLog("[CloudChat] native tool: %@", toolName)
        return await NativeToolRegistry.shared.execute(name: toolName, args: args)
    }

    // MARK: - Transport

    /// Chat Completions can drop a keep-alive connection between the multiple round-trips of a
    /// tool-calling loop (URLError -1005 "network connection lost", or a transient timeout). These
    /// are almost always recoverable, so retry once on a fresh connection before surfacing an error.
    nonisolated static func dataWithRetry(for request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await URLSession.shared.data(for: request)
        } catch let error as URLError where
            [.networkConnectionLost, .timedOut, .cannotConnectToHost, .cannotFindHost].contains(error.code) {
            NSLog("[CloudChat] transient network error (%d) — retrying once", error.errorCode)
            try? await Task.sleep(nanoseconds: 600_000_000)
            return try await URLSession.shared.data(for: request)
        }
    }

    /// Like `dataWithRetry`, for streamed requests: retries once, only if the connection failed
    /// before any byte arrived (so nothing can have been spoken yet).
    nonisolated static func bytesWithRetry(for request: URLRequest) async throws -> (URLSession.AsyncBytes, URLResponse) {
        do {
            return try await URLSession.shared.bytes(for: request)
        } catch let error as URLError where
            [.networkConnectionLost, .timedOut, .cannotConnectToHost, .cannotFindHost].contains(error.code) {
            NSLog("[CloudChat] transient network error (%d) — retrying stream once", error.errorCode)
            try? await Task.sleep(nanoseconds: 600_000_000)
            return try await URLSession.shared.bytes(for: request)
        }
    }

    /// The full assistant message dict (content and/or tool_calls) from a Chat Completions response.
    nonisolated static func firstMessage(from data: Data) -> [String: Any]? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any] else {
            return nil
        }
        return message
    }

    nonisolated static func errorMessage(from data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let error = obj["error"] as? [String: Any], let message = error["message"] as? String {
            return message
        }
        // xAI returns {"error": "…"} / {"code": …, "error": "…"} with a plain string.
        return obj["error"] as? String
    }
}

enum CloudChatError: LocalizedError {
    case noResponse(String)
    case emptyReply(String)
    case api(String, String)

    var errorDescription: String? {
        switch self {
        case .noResponse(let label): return "No response from \(label)."
        case .emptyReply(let label): return "\(label) returned an empty reply."
        case .api(let label, let detail): return "\(label) error: \(detail)"
        }
    }
}

/// Builds one assistant turn from the SSE lines of a streamed Chat Completions response
/// (`data: {"choices":[{"delta":{"content":"…","tool_calls":[…]}}]}` … `data: [DONE]`).
/// Pure logic, unit-tested in StreamingTests.
struct ChatStreamAccumulator {
    struct Call { var id = ""; var name = ""; var arguments = "" }

    private(set) var content = ""
    private(set) var finished = false
    private(set) var errorText: String?
    private var calls: [Int: Call] = [:]

    /// Tool calls in order; incomplete ones (no name) are dropped.
    var toolCalls: [Call] {
        calls.keys.sorted().compactMap { key -> Call? in
            guard var call = calls[key], !call.name.isEmpty else { return nil }
            if call.id.isEmpty { call.id = "call_\(key)" }
            return call
        }
    }

    /// The assistant message to append to the history before the tool results.
    var assistantMessage: [String: Any] {
        [
            "role": "assistant",
            "content": content.isEmpty ? NSNull() : content,
            "tool_calls": toolCalls.map { call -> [String: Any] in
                ["id": call.id, "type": "function", "function": ["name": call.name, "arguments": call.arguments]]
            }
        ]
    }

    /// Feeds one raw line. Returns true when it added text.
    @discardableResult
    mutating func ingest(line raw: String) -> Bool {
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.hasPrefix("data:") else { return false }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { finished = true; return false }
        guard let data = payload.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        if let err = obj["error"] as? [String: Any] {
            errorText = err["message"] as? String ?? "stream error"
            return false
        }
        if let err = obj["error"] as? String { errorText = err; return false }
        guard let choice = (obj["choices"] as? [[String: Any]])?.first else { return false }
        let before = content.count
        apply((choice["delta"] as? [String: Any]) ?? (choice["message"] as? [String: Any]) ?? [:])
        return content.count > before
    }

    /// Adds a delta (or a whole message) to the turn.
    mutating func apply(_ part: [String: Any]) {
        if var text = part["content"] as? String, !text.isEmpty {
            if content.isEmpty { text = String(text.drop(while: { $0.isWhitespace })) }   // spoken offsets start at 0
            content += text
        }
        if let list = part["tool_calls"] as? [[String: Any]] {
            for (position, item) in list.enumerated() {
                let index = (item["index"] as? Int) ?? position
                var call = calls[index] ?? Call()
                if let id = item["id"] as? String, !id.isEmpty { call.id = id }
                if let fn = item["function"] as? [String: Any] {
                    if let name = fn["name"] as? String, !name.isEmpty { call.name = name }
                    if let args = fn["arguments"] as? String { call.arguments += args }
                }
                calls[index] = call
            }
        }
    }
}
