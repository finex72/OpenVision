// Nova - NovaStore.swift
// Daten vom Nova-Gehirn für alle Nova-Bildschirme. Alles kommt über NovaAPI (/nova/api/*).

import SwiftUI

struct NovaFact: Identifiable, Equatable {
    let id: Int
    let text: String
    let category: String
    let ts: Double
    let source: String
    let confidence: Double
}

struct NovaGroup: Identifiable {
    let id: String
    let facts: [NovaFact]
}

struct NovaProvider: Identifiable {
    let id: String
    let available: Bool
    let paid: Bool
    let limitedUntil: Double?
    let requestsToday: Int
    let requestsTotal: Int
    let tokensToday: Int
    let tokensTotal: Int
    let lastMs: Int?
    let spent: Double?
    let cap: Double?
}

struct NovaCapability {
    let status: String   // bereit | aus | fehlt
    let hint: String
}

/// Deutsche Namen und Symbole für Kategorien, Anbieter und Modi.
enum NovaNames {
    static func category(_ c: String) -> String {
        switch c {
        case "People": return "Menschen"
        case "Places": return "Orte"
        case "Routines": return "Routinen"
        case "Preferences": return "Vorlieben"
        case "Health": return "Gesundheit"
        case "Work": return "Arbeit"
        case "Interests": return "Interessen"
        case "Plans": return "Pläne"
        case "Learning": return "Lernen"
        case "Travel": return "Reisen"
        case "Food": return "Essen"
        default: return "Sonstiges"
        }
    }

    static func categoryIcon(_ c: String) -> String {
        switch c {
        case "People": return "person.2"
        case "Places": return "mappin.and.ellipse"
        case "Routines": return "repeat"
        case "Preferences": return "heart"
        case "Health": return "heart.text.square"
        case "Work": return "briefcase"
        case "Interests": return "star"
        case "Plans": return "calendar"
        case "Learning": return "graduationcap"
        case "Travel": return "airplane"
        case "Food": return "fork.knife"
        default: return "tray"
        }
    }

    static func provider(_ p: String) -> String {
        switch p {
        case "claude_code", "claude": return "Claude"
        case "gemini": return "Gemini"
        case "openai", "chatgpt": return "ChatGPT"
        case "deepseek": return "DeepSeek"
        case "groq": return "Groq"
        case "openrouter": return "OpenRouter"
        case "ollama": return "Ollama (lokal)"
        default: return p.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    static func source(_ s: String) -> String {
        switch s {
        case "app": return "von dir"
        case "kamera": return "Kamera"
        case "": return "Gespräch"
        default: return s
        }
    }
}

@MainActor
final class NovaStore: ObservableObject {
    static let nameLead = "Mein Name ist "

    @Published var online = false
    @Published var problem: String?
    @Published var claudeReady = false

    @Published var mode = "Assistent"
    @Published var modes: [String] = []

    @Published var facts: [NovaFact] = []          // neueste zuerst
    @Published var groups: [NovaGroup] = []

    @Published var answerLength = "normal"
    @Published var visionMemory = false
    @Published var defaultProvider: String?
    @Published var defaultModel: String?
    @Published var modelOrder: [String] = []
    @Published var providers: [NovaProvider] = []

    @Published var capabilities: [String: NovaCapability] = [:]
    @Published var mitschnittOn = false
    @Published var mitschnittCount = 0
    @Published var summary = ""
    /// Gast-Modus: nur sichtbar, wenn das Gehirn GET /nova/api/guest kennt.
    @Published var guestSupported = false
    @Published var guestOn = false

    var api: NovaAPI?

    var userName: String? {
        facts.first(where: { $0.text.hasPrefix(Self.nameLead) })
            .map { String($0.text.dropFirst(Self.nameLead.count)) }
    }

    // MARK: Lesen

    private func number(_ any: Any?) -> Double? { (any as? NSNumber)?.doubleValue }

    func refreshCore() async {
        guard let api else {
            online = false
            problem = "Adresse und Token fehlen (Einstellungen > AI Backend > OpenAI)."
            return
        }
        do {
            let s = try await api.call("GET", "/status")
            online = (s["brain"] as? String) == "ok"
            claudeReady = s["claude"] as? Bool ?? false
            let m = try await api.call("GET", "/mode")
            modes = m["modes"] as? [String] ?? []
            mode = m["mode"] as? String ?? mode
            let p = try await api.call("GET", "/profile")
            parseProfile(p)
            if let g = try? await api.call("GET", "/guest") {
                guestSupported = true
                guestOn = g["on"] as? Bool ?? false
            } else {
                guestSupported = false
            }
            problem = nil
        } catch {
            online = false
            problem = "Gehirn nicht erreichbar. Läuft Tailscale?"
        }
    }

    private func parseProfile(_ p: [String: Any]) {
        let raw = p["categories"] as? [String: Any] ?? [:]
        var all: [NovaFact] = []
        var result: [NovaGroup] = []
        for name in raw.keys.sorted() {
            let items = raw[name] as? [[String: Any]] ?? []
            let list: [NovaFact] = items.compactMap { d in
                guard let id = (d["id"] as? NSNumber)?.intValue, let text = d["text"] as? String else { return nil }
                return NovaFact(id: id, text: text, category: name, ts: number(d["ts"]) ?? 0,
                                source: d["source"] as? String ?? "", confidence: number(d["confidence"]) ?? 1)
            }
            let sorted = list.sorted { $0.ts > $1.ts }
            if !sorted.isEmpty { result.append(NovaGroup(id: name, facts: sorted)) }
            all += sorted
        }
        groups = result.sorted { $0.facts.count > $1.facts.count }
        facts = all.sorted { $0.ts > $1.ts }
        // Names and places from memory help Apple's recognizer (contextualStrings).
        let named = all.filter { ["People", "Places"].contains($0.category) }.map(\.text)
        UserDefaults.standard.set(WakeWordLogic.contextWords(fromFacts: named), forKey: "novaContextWords")
    }

    func loadAI() async {
        guard let api else { return }
        if let s = try? await api.call("GET", "/settings") {
            answerLength = s["answer_length"] as? String ?? answerLength
            visionMemory = (s["vision_memory"] as? [String: Any])?["on"] as? Bool ?? visionMemory
            modelOrder = s["model_order"] as? [String] ?? []
            let d = s["default_model"] as? [String: Any]
            defaultProvider = d?["provider"] as? String
            defaultModel = d?["model"] as? String
        }
        if let u = try? await api.call("GET", "/usage") {
            let raw = u["providers"] as? [String: Any] ?? [:]
            var list: [NovaProvider] = []
            for (name, value) in raw {
                guard let d = value as? [String: Any] else { continue }
                list.append(NovaProvider(
                    id: name,
                    available: d["available"] as? Bool ?? false,
                    paid: d["paid"] as? Bool ?? false,
                    limitedUntil: number(d["limited_until"]),
                    requestsToday: Int(number(d["requests_today"]) ?? 0),
                    requestsTotal: Int(number(d["requests_total"]) ?? 0),
                    tokensToday: Int(number(d["tokens_today"]) ?? 0),
                    tokensTotal: Int(number(d["tokens_total"]) ?? 0),
                    lastMs: number(d["last_ms"]).map { Int($0) },
                    spent: number(d["spent_usd"]),
                    cap: number(d["cap_usd"])))
            }
            // Reihenfolge des Routers, Unbekannte hinten
            providers = list.sorted { a, b in
                let ia = modelOrder.firstIndex(of: a.id) ?? 999
                let ib = modelOrder.firstIndex(of: b.id) ?? 999
                return ia == ib ? a.id < b.id : ia < ib
            }
        }
    }

    func loadDevices() async {
        guard let api else { return }
        if let any = try? await api.callAny("GET", "/capabilities"), let list = any as? [[String: Any]] {
            var map: [String: NovaCapability] = [:]
            for c in list {
                guard let id = c["id"] as? String else { continue }
                map[id] = NovaCapability(status: c["status"] as? String ?? "", hint: c["hinweis"] as? String ?? "")
            }
            capabilities = map
        }
        if let s = try? await api.call("GET", "/settings") {
            visionMemory = (s["vision_memory"] as? [String: Any])?["on"] as? Bool ?? visionMemory
        }
        if let m = try? await api.call("GET", "/mitschnitt") {
            mitschnittOn = m["on"] as? Bool ?? false
            mitschnittCount = Int(number(m["count"]) ?? 0)
        }
    }

    // MARK: Schreiben

    func setMode(_ m: String) async {
        let old = mode
        mode = m
        do {
            _ = try await api?.call("PUT", "/mode", body: ["mode": m])
        } catch {
            mode = old
            problem = "Modus konnte nicht gewechselt werden."
        }
    }

    func setAnswerLength(_ v: String) async {
        let old = answerLength
        answerLength = v
        do { _ = try await api?.call("PUT", "/settings", body: ["answer_length": v]) }
        catch { answerLength = old }
    }

    func setVisionMemory(_ on: Bool) async {
        let old = visionMemory
        visionMemory = on
        do { _ = try await api?.call("PUT", "/settings", body: ["vision_memory": ["on": on]]) }
        catch { visionMemory = old }
    }

    /// Guest mode can also end by voice ("Gastmodus aus"): re-read it after each turn.
    func refreshGuest() async {
        guard let api, let g = try? await api.call("GET", "/guest") else { return }
        guestSupported = true
        guestOn = g["on"] as? Bool ?? false
    }

    func setGuest(_ on: Bool) async {
        let old = guestOn
        guestOn = on
        do { _ = try await api?.call("PUT", "/guest", body: ["on": on]) }
        catch { guestOn = old }
    }

    func syncFastCamera(_ on: Bool, _ interval: Double) async {
        _ = try? await api?.call("PUT", "/settings", body: ["fast_camera": ["on": on, "interval_s": interval]])
    }

    func addFact(_ text: String, category: String = "") async -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let api else { return false }
        do {
            _ = try await api.call("POST", "/memory/facts", body: ["text": t, "category": category])
            await refreshCore()
            return true
        } catch { return false }
    }

    func saveName(_ name: String) async -> Bool {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, let api else { return false }
        let text = Self.nameLead + n
        do {
            if let old = facts.first(where: { $0.text.hasPrefix(Self.nameLead) }) {
                _ = try await api.call("PUT", "/memory/facts/\(old.id)", body: ["text": text, "category": "People"])
            } else {
                _ = try await api.call("POST", "/memory/facts", body: ["text": text, "category": "People"])
            }
            await refreshCore()
            return true
        } catch { return false }
    }

    func editFact(_ id: Int, _ text: String) async {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        _ = try? await api?.call("PUT", "/memory/facts/\(id)", body: ["text": t])
        await refreshCore()
    }

    func deleteFact(_ id: Int) async {
        _ = try? await api?.call("DELETE", "/memory/facts/\(id)")
        await refreshCore()
    }

    func device(_ tool: String, _ args: [String: Any]) async {
        _ = try? await api?.call("POST", "/device", body: ["tool": tool, "args": args], timeout: 30)
    }

    func setMitschnitt(_ on: Bool) async {
        let old = mitschnittOn
        mitschnittOn = on
        do { _ = try await api?.call("PUT", "/mitschnitt/state", body: ["on": on]) }
        catch { mitschnittOn = old }
    }

    func deleteMitschnitt(_ query: String) async {
        _ = try? await api?.call("DELETE", "/mitschnitt?" + query)
        await loadDevices()
    }

    func summarize() async {
        do {
            let r = try await api?.call("POST", "/mitschnitt/summary", body: ["minutes": 60], timeout: 70)
            summary = r?["summary"] as? String ?? "Keine Zusammenfassung möglich."
        } catch {
            summary = "Keine Zusammenfassung möglich."
        }
    }
}
