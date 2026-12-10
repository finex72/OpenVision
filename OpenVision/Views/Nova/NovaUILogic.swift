// Nova - NovaUILogic.swift
// Reine Logik der Oberfläche (kein SwiftUI, kein Netz): Zustand, Sätze, Fehler in Klartext, Werkzeug-Karten,
// Feedback, Beispiele, Verlauf. Klein gehalten, damit sie testbar ist (OpenVisionTests/NovaUILogicTests).

import Foundation

// MARK: - Zustand

enum NovaPhase: Equatable {
    case standby, waiting, starting, listening, thinking, tool(String), speaking, live

    /// Läuft gerade ein Gespräch (nicht nur Warten auf das Weckwort)?
    var isBusy: Bool {
        switch self {
        case .standby, .waiting: return false
        default: return true
        }
    }
}

enum NovaPhaseLogic {
    /// `tool`: Name des Werkzeugs, das gerade läuft (nil = keins). `capturing`: das Weckwort fiel, die Äußerung wird aufgenommen.
    static func phase(agent: VoiceAgentViewModel.AgentState, capturing: Bool, listening: Bool,
                      wakeWordEnabled: Bool, tool: String?) -> NovaPhase {
        switch agent {
        case .connecting: return .starting
        case .thinking, .toolRunning:
            if let tool, !tool.isEmpty { return .tool(tool) }
            return agent == .toolRunning ? .tool("") : .thinking
        case .speaking: return .speaking
        case .liveVideo: return .live
        case .listening: return .listening
        case .idle:
            if capturing { return .listening }
            return (listening && wakeWordEnabled) ? .waiting : .standby
        }
    }

    static func label(_ p: NovaPhase) -> String {
        switch p {
        case .standby: return "Bereit"
        case .waiting: return "Wartet auf das Weckwort"
        case .starting: return "Verbindet"
        case .listening: return "Hört zu"
        case .thinking: return "Denkt nach"
        case .tool(let n):
            let t = NovaToolNames.german(n)
            return t.isEmpty ? "Führt aus" : "Führt aus: \(t)"
        case .speaking: return "Spricht"
        case .live: return "Live-Video"
        }
    }

    static func icon(_ p: NovaPhase) -> String {
        switch p {
        case .standby: return "moon.zzz"
        case .waiting: return "ear"
        case .starting: return "antenna.radiowaves.left.and.right"
        case .listening: return "mic.fill"
        case .thinking: return "ellipsis"
        case .tool: return "gearshape"
        case .speaking: return "speaker.wave.2.fill"
        case .live: return "video.fill"
        }
    }
}

enum NovaToolNames {
    static func german(_ name: String) -> String {
        switch name {
        case "set_timer": return "Timer"
        case "start_pomodoro": return "Pomodoro"
        case "create_reminder": return "Erinnerung"
        case "calendar": return "Kalender"
        case "note": return "Notiz"
        case "copy_to_clipboard": return "Zwischenablage"
        case "call": return "Anruf"
        case "identify_song": return "Song erkennen"
        case "play_music": return "Musik"
        case "meetings": return "Meetings"
        case "search_docs": return "Dokumente"
        case "web_search", "web_suche": return "Websuche"
        case "take_photo", "capture_photo", "take_picture": return "Foto"
        case "describe_scene", "what_do_you_see", "look": return "Bild ansehen"
        default: return name.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    static func icon(_ name: String) -> String {
        switch name {
        case "set_timer": return "timer"
        case "start_pomodoro": return "hourglass"
        case "create_reminder": return "bell"
        case "calendar": return "calendar"
        case "note": return "note.text"
        case "copy_to_clipboard": return "doc.on.clipboard"
        case "call": return "phone"
        case "identify_song": return "waveform"
        case "play_music": return "music.note"
        case "meetings": return "person.2"
        case "web_search", "web_suche": return "globe"
        default: return "gearshape"
        }
    }
}

// MARK: - Antwort satzweise

enum NovaSentences {
    private static let abbreviations: Set<String> = ["z.", "b.", "bzw.", "ca.", "dr.", "d.h.", "u.a.", "usw.", "nr.", "bspw.", "vs.", "etc."]

    /// Teilt Text an Satzenden (. ! ? … und Zeilenumbruch). Zahlen wie 3.5 und Abkürzungen (z. B.) trennen nicht.
    /// Der unfertige Rest steht als letzter Eintrag.
    static func split(_ text: String) -> [String] {
        let chars = Array(text)
        var out: [String] = []
        var cur = ""
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            cur.append(ch)
            var ends = false
            if ch == "!" || ch == "?" || ch == "…" || ch == "।" || ch == "\n" {
                ends = true
            } else if ch == "." {
                let next: Character? = i + 1 < chars.count ? chars[i + 1] : nil
                if next == nil {
                    ends = true
                } else if let n = next, n.isWhitespace {
                    let lastWord = cur.split(whereSeparator: { $0.isWhitespace }).last.map { String($0).lowercased() } ?? ""
                    ends = !abbreviations.contains(lastWord)
                }
            }
            if ends {
                // Folge-Satzzeichen (?!, ..., Anführungszeichen) gehören noch zum Satz.
                while i + 1 < chars.count, "!?.\"“”«»)".contains(chars[i + 1]) {
                    i += 1
                    cur.append(chars[i])
                }
                let t = cur.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { out.append(t) }
                cur = ""
            }
            i += 1
        }
        let rest = cur.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rest.isEmpty { out.append(rest) }
        return out
    }
}

// MARK: - Fehler in Klartext

struct NovaProblem: Equatable {
    let title: String
    let hint: String
    /// Sinnvoll, es noch einmal zu versuchen?
    let retry: Bool
}

enum NovaProblems {
    /// Macht die (meist englischen) Meldungen der Sprachsitzung zu deutschem Klartext mit nächstem Schritt.
    static func from(_ raw: String) -> NovaProblem {
        let m = raw.lowercased()
        func has(_ parts: String...) -> Bool { parts.contains { m.contains($0) } }
        if has("not authorized", "nicht erlaubt") {
            return NovaProblem(title: "Spracherkennung ist nicht erlaubt",
                               hint: "Erlaube Mikrofon und Spracherkennung in den iOS-Einstellungen unter Nova.", retry: false)
        }
        if has("please configure", "configure") {
            return NovaProblem(title: "Nova ist noch nicht eingerichtet",
                               hint: "Trage in den Einstellungen die Adresse und den Token deines Brains ein.", retry: false)
        }
        if has("meeting notes are running") {
            return NovaProblem(title: "Die Meeting-Notizen laufen noch",
                               hint: "Beende sie zuerst, dann kann Nova zuhören.", retry: false)
        }
        if has("-1009", "internet connection appears to be offline", "not connected to the internet") {
            return NovaProblem(title: "Kein Internet",
                               hint: "Prüfe WLAN oder Mobilfunk am iPhone und versuche es noch einmal.", retry: true)
        }
        if has("-1001", "timed out", "timeout") {
            return NovaProblem(title: "Das Brain antwortet nicht",
                               hint: "Es dauert zu lange. Läuft der Rechner und ist Tailscale an?", retry: true)
        }
        if has("-1004", "could not connect to the server", "cannot connect", "-1003", "hostname could not be found") {
            return NovaProblem(title: "Das Brain ist nicht erreichbar",
                               hint: "Läuft der Rechner, und ist Tailscale auf dem iPhone an?", retry: true)
        }
        if has("401", "403", "unauthorized", "forbidden") {
            return NovaProblem(title: "Der Token stimmt nicht",
                               hint: "Kopiere den Token des Brains neu in die Einstellungen.", retry: false)
        }
        if has("failed to connect", "couldn't reconnect") {
            return NovaProblem(title: "Verbindung fehlgeschlagen",
                               hint: "Nova konnte die Sprache nicht verbinden. Versuche es noch einmal.", retry: true)
        }
        if has("audio capture", "audio engine") {
            return NovaProblem(title: "Das Mikrofon startet nicht",
                               hint: "Eine andere App nutzt es vielleicht. Beende sie und versuche es noch einmal.", retry: true)
        }
        if has("couldn't capture a photo", "glasses camera", "connect your glasses") {
            return NovaProblem(title: "Kein Bild von der Brille",
                               hint: "Setze die Brille auf und öffne die Meta-AI-App, dann klappt es.", retry: true)
        }
        if has("failed to send", "failed to") {
            return NovaProblem(title: "Das hat nicht geklappt",
                               hint: "Nova konnte die Frage nicht senden. Versuche es noch einmal.", retry: true)
        }
        // Schon Deutsch oder unbekannt: Text unverändert zeigen, statt etwas zu erfinden.
        return NovaProblem(title: raw, hint: "", retry: true)
    }
}

// MARK: - Werkzeug-Karte

struct NovaToolCard: Equatable, Identifiable, Sendable {
    enum Kind: Equatable, Sendable { case timer, song, music, reminder, calendar, note, call, clipboard, generic, failed }

    let id: UUID
    let kind: Kind
    let title: String
    let detail: String
    let icon: String
    /// Nur Timer.
    let endsAt: Date?
    let totalSeconds: Int?
    let createdAt: Date
}

enum NovaToolCards {
    static func make(name: String, args: [String: Any], result: String?, now: Date = Date()) -> NovaToolCard {
        let title = NovaToolNames.german(name)
        let baseIcon = NovaToolNames.icon(name)
        let text = trimmed(result ?? "")
        func card(_ kind: NovaToolCard.Kind, _ title: String, _ detail: String, ends: Date? = nil, total: Int? = nil,
                  icon: String? = nil) -> NovaToolCard {
            NovaToolCard(id: UUID(), kind: kind, title: title, detail: detail, icon: icon ?? baseIcon,
                         endsAt: ends, totalSeconds: total, createdAt: now)
        }
        guard result != nil else { return card(.failed, title, "Das hat nicht geklappt.", icon: "exclamationmark.triangle") }
        switch name {
        case "set_timer":
            if let s = seconds(args["seconds"]), (1...86400).contains(s), text.lowercased().hasPrefix("timer set") {
                let label = (args["label"] as? String).map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
                return card(.timer, label.isEmpty ? "Timer" : label.capitalized, NovaDuration.text(s),
                            ends: now.addingTimeInterval(TimeInterval(s)), total: s)
            }
            return card(.failed, "Timer", text.isEmpty ? "Der Timer konnte nicht gesetzt werden." : text, icon: "exclamationmark.triangle")
        case "identify_song": return card(.song, "Song", text)
        case "play_music": return card(.music, "Musik", text)
        case "create_reminder": return card(.reminder, title, text)
        case "calendar": return card(.calendar, title, text)
        case "note": return card(.note, title, text)
        case "call": return card(.call, title, text)
        case "copy_to_clipboard": return card(.clipboard, title, text)
        default: return card(.generic, title, text)
        }
    }

    private static func trimmed(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count > 160 ? String(t.prefix(157)) + "…" : t
    }

    private static func seconds(_ v: Any?) -> Int? {
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }
}

enum NovaDuration {
    /// 90 -> "1 Min 30 Sek", 3600 -> "1 Std", 45 -> "45 Sek"
    static func text(_ total: Int) -> String {
        let t = max(0, total)
        let h = t / 3600, m = (t % 3600) / 60, s = t % 60
        var parts: [String] = []
        if h > 0 { parts.append("\(h) Std") }
        if m > 0 { parts.append("\(m) Min") }
        if s > 0 || parts.isEmpty { parts.append("\(s) Sek") }
        return parts.joined(separator: " ")
    }

    /// 272 -> "04:32", 3725 -> "1:02:05"
    static func clock(_ total: Int) -> String {
        let t = max(0, total)
        let h = t / 3600, m = (t % 3600) / 60, s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    /// Anteil, der noch übrig ist (1 = voll, 0 = abgelaufen).
    static func remainingFraction(endsAt: Date, total: Int, now: Date) -> Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, endsAt.timeIntervalSince(now) / Double(total)))
    }
}

// MARK: - Feedback (Daumen unter der Antwort)

enum NovaFeedbackKind: String, CaseIterable, Identifiable {
    case tooLong = "zu_lang"
    case misheard = "falsch_verstanden"
    case great = "super"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .tooLong: return "Zu lang"
        case .misheard: return "Falsch verstanden"
        case .great: return "Super"
        }
    }

    var icon: String {
        switch self {
        case .tooLong: return "text.append"
        case .misheard: return "ear.trianglebadge.exclamationmark"
        case .great: return "hand.thumbsup"
        }
    }
}

enum NovaFeedback {
    /// Körper für POST /nova/api/feedback. Texte werden gekürzt, damit nichts Riesiges ans Brain geht.
    static func body(kind: NovaFeedbackKind, question: String, answer: String, mode: String, now: Date = Date()) -> [String: Any] {
        func cut(_ s: String) -> String { s.count > 600 ? String(s.prefix(600)) : s }
        return ["rating": kind.rawValue, "question": cut(question), "answer": cut(answer),
                "mode": mode, "ts": now.timeIntervalSince1970]
    }
}

// MARK: - Haptik

enum NovaHapticEvent: Equatable { case listeningStart, replyEnd }

enum NovaHapticLogic {
    /// Leicht beim Zuhören-Start und am Antwort-Ende, sonst nichts. Antwort-Ende hat Vorrang.
    static func event(from old: NovaPhase, to new: NovaPhase) -> NovaHapticEvent? {
        if old == .speaking && new != .speaking { return .replyEnd }
        if new == .listening && old != .listening { return .listeningStart }
        return nil
    }
}

// MARK: - Beispiele (aus dem Fähigkeiten-Katalog des Brains)

struct NovaExample: Identifiable, Equatable {
    let icon: String
    let phrase: String
    let detail: String
    var id: String { phrase }
}

enum NovaExamples {
    static let all: [NovaExample] = [
        NovaExample(icon: "timer", phrase: "Stell einen Timer auf zehn Minuten", detail: "Läuft auf dem iPhone und klingelt"),
        NovaExample(icon: "music.note", phrase: "Spiel ruhige Musik auf Spotify", detail: "Öffnet Spotify auf dem Handy"),
        NovaExample(icon: "cloud.sun", phrase: "Recherchiere, wie das Wetter am Wochenende wird", detail: "Sucht im Web, ein klarer Satz"),
        NovaExample(icon: "eye", phrase: "Was sehe ich?", detail: "Nutzt das letzte Bild der Brille"),
        NovaExample(icon: "brain.head.profile", phrase: "Ich bin allergisch gegen Nüsse", detail: "Nova merkt es sich von selbst"),
        NovaExample(icon: "phone", phrase: "Ruf Mama an", detail: "Startet den Anruf auf dem Handy")
    ]
}

// MARK: - Zuletzt

struct NovaRecentItem: Equatable, Identifiable {
    let id: UUID
    let question: String
    let answer: String
    let date: Date
}

enum NovaRecent {
    /// Die letzten Fragen über alle Gespräche, neueste zuerst, jeweils mit der folgenden Antwort.
    static func latest(_ conversations: [Conversation], limit: Int = 3) -> [NovaRecentItem] {
        var items: [NovaRecentItem] = []
        for c in conversations {
            for (i, m) in c.messages.enumerated() where m.role == .user {
                let q = m.content.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !q.isEmpty else { continue }
                let a = c.messages.dropFirst(i + 1).first(where: { $0.role == .assistant })?.content ?? ""
                items.append(NovaRecentItem(id: m.id, question: q,
                                            answer: a.trimmingCharacters(in: .whitespacesAndNewlines), date: m.timestamp))
            }
        }
        return Array(items.sorted { $0.date > $1.date }.prefix(limit))
    }
}
