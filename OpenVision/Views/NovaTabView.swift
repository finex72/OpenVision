// Nova - NovaTabView.swift
// Zugang zum Nova-Gehirn (/nova/api/*). Adresse und Token stammen aus Settings > AI Backend > OpenAI
// (Adresse ohne das abschließende /v1). Die Oberfläche liegt in Views/Nova/.

import Foundation

struct NovaAPI {
    let base: String   // z. B. https://pc.tailnet.ts.net  (ohne /v1)
    let token: String

    init?(settings: AppSettings) {
        var url = settings.openAIBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if url.hasSuffix("/") { url.removeLast() }
        if url.hasSuffix("/v1") { url.removeLast(3) }
        guard !url.isEmpty, !settings.openAIAPIKey.isEmpty else { return nil }
        base = url
        token = settings.openAIAPIKey
    }

    /// Antwort als beliebiges JSON (Objekt oder Liste); leere Antwort ergibt ein leeres Objekt.
    func callAny(_ method: String, _ path: String, body: [String: Any]? = nil, timeout: TimeInterval = 20) async throws -> Any {
        guard let url = URL(string: base + "/nova/api" + path) else { throw URLError(.badURL) }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        let parsed: Any? = try? JSONSerialization.jsonObject(with: data)
        return parsed ?? [String: Any]()
    }

    func call(_ method: String, _ path: String, body: [String: Any]? = nil, timeout: TimeInterval = 20) async throws -> [String: Any] {
        let any = try await callAny(method, path, body: body, timeout: timeout)
        return any as? [String: Any] ?? [:]
    }
}
