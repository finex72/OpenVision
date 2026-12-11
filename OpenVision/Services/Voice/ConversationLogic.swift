// Nova - ConversationLogic.swift
// Reine Logik fürs natürliche Gespräch (ohne Mikrofon, getestet in ConversationLogicTests):
// Folgefenster nach einer Antwort, Echo-Erkennung fürs Dazwischenreden, Sprechtempo.

import AVFoundation
import Foundation

/// Folgefenster: nach einer Antwort bleibt das Mikro offen, ein Weckwort ist dort nicht nötig.
enum FollowUpLogic {
    static let enabledKey = "novaFollowUp"
    static let secondsKey = "novaFollowUpSeconds"
    static let bargeInKey = "novaBargeIn"
    static let defaultSeconds: TimeInterval = 5
    /// Auf eine Rückfrage ("Soll ich …?") wartet Nova länger.
    static let questionSeconds: TimeInterval = 8
    static let allowed: ClosedRange<TimeInterval> = 3...15

    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    static var bargeInEnabled: Bool { UserDefaults.standard.object(forKey: bargeInKey) as? Bool ?? true }
    static var seconds: TimeInterval {
        UserDefaults.standard.object(forKey: secondsKey) as? Double ?? defaultSeconds
    }

    /// Endet die Antwort mit einer Frage?
    static func isQuestion(_ reply: String) -> Bool {
        let t = reply.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"“”„'»«)")))
        return t.hasSuffix("?")
    }

    /// Länge des Fensters in Sekunden; 0 = kein Folgefenster.
    static func window(reply: String, base: TimeInterval, enabled: Bool) -> TimeInterval {
        guard enabled else { return 0 }
        let b = min(allowed.upperBound, max(allowed.lowerBound, base))
        return isQuestion(reply) ? max(b, questionSeconds) : b
    }

    static func remaining(endsAt: Date, now: Date = Date()) -> TimeInterval {
        max(0, endsAt.timeIntervalSince(now))
    }
}

/// Eigene Stimme im Mikro: Beim Sprechen hört das iPhone Nova mit. Dazwischenreden zählt nur, was nicht
/// zum gerade gesprochenen Text passt (siehe VoiceCommandService, Zustand .processing).
enum EchoLogic {
    /// Kleingeschrieben, ohne Akzente und Satzzeichen.
    static func fold(_ word: String) -> String {
        word.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }

    static func tokens(_ text: String) -> Set<String> {
        Set(text.split(whereSeparator: { $0.isWhitespace }).map { fold(String($0)) }.filter { !$0.isEmpty })
    }

    /// Wort kommt (auch als Wortanfang/Endung-Variante ab 4 Buchstaben) im gesprochenen Text vor.
    static func isEcho(_ word: String, spoken: Set<String>) -> Bool {
        let w = fold(word)
        if w.isEmpty || spoken.contains(w) { return true }
        guard w.count >= 4 else { return false }
        return spoken.contains { $0.count >= 4 && ($0.hasPrefix(w) || w.hasPrefix($0)) }
    }

    /// Wörter des Gehörten, die nicht Nova selbst waren (Originalschreibweise).
    static func userWords(heard: String, spoken: String) -> [String] {
        let s = tokens(spoken)
        return heard.split(whereSeparator: { $0.isWhitespace }).map(String.init).filter { !isEcho($0, spoken: s) }
    }

    /// Echofreier Text der Äußerung.
    static func userPart(heard: String, spoken: String) -> String {
        userWords(heard: heard, spoken: spoken).joined(separator: " ")
    }

    /// Spricht der Nutzer gerade dazwischen? Mindestens zwei fremde Wörter (ab 3 Buchstaben), und die machen
    /// mindestens die Hälfte des Gehörten aus; so löst das Echo mit ein, zwei verhörten Wörtern nichts aus.
    static func isBargeIn(heard: String, spoken: String) -> Bool {
        let all = heard.split(whereSeparator: { $0.isWhitespace }).filter { fold(String($0)).count >= 3 }
        let novel = userWords(heard: heard, spoken: spoken).filter { fold($0).count >= 3 }
        return novel.count >= 2 && novel.count * 2 >= all.count
    }
}

/// Sprechtempo der Systemstimme: Faktor 0,7 bis 1,3 auf das Standardtempo.
enum SpeechTempo {
    static let key = "novaSpeechTempo"
    static let range: ClosedRange<Double> = 0.7...1.3

    static func rate(factor: Double?) -> Float {
        let f = min(range.upperBound, max(range.lowerBound, factor ?? 1))
        return min(AVSpeechUtteranceMaximumSpeechRate, max(AVSpeechUtteranceMinimumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * Float(f)))
    }
}
