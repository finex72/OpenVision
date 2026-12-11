// Nova - EndpointLogic.swift
// Wann ist eine Äußerung zu Ende? Reine Logik (ohne Mikrofon), getestet in EndpointLogicTests.
//
// Grundsatz: lieber eine halbe Sekunde zu spät als mitten im Satz abschneiden. Die Stille, die
// wir abwarten, hängt davon ab, wie der Satz klingt: ein offener Satz ("…und", "…weil", "ähm")
// bekommt deutlich mehr Zeit als ein abgeschlossener.

import Foundation

enum EndpointLogic {
    /// Längste Äußerung (Erzählungen sind erlaubt), danach wird abgeschickt.
    static let maxTurnSeconds: TimeInterval = 60
    /// Ohne ein einziges Wort so lange warten, dann zurück in den Ruhezustand.
    static let noSpeechSeconds: TimeInterval = 10
    /// Stille nach einem abgeschlossenen Satz.
    static let closedSilence: TimeInterval = 1.3
    /// Stille nach einem Wort ohne erkennbares Ende.
    static let normalSilence: TimeInterval = 1.5
    /// Stille, wenn der Satz grammatisch offen klingt.
    static let openSilence: TimeInterval = 2.4
    /// Die Sprachaktivitätserkennung meldet das Ende erst nach dieser eigenen Wartezeit.
    static let vadHysteresis: TimeInterval = 0.75
    /// Ohne Stimmerkennung (nur Apple-Text) kommen Teilergebnisse in Schüben; deshalb mehr Zuschlag.
    static let transcriptOnlyExtra: TimeInterval = 1.0
    /// Kürzer als das ist Husten, Klicken oder Echo, keine Äußerung.
    static let minSpeechSeconds: TimeInterval = 0.4

    /// Wörter, nach denen niemand fertig ist (Deutsch, Englisch, Hinglish).
    static let openEndings: Set<String> = [
        "und", "aber", "oder", "weil", "dass", "ob", "wenn", "dann", "also", "sondern", "damit", "obwohl", "ähm", "äh", "ähh", "ahm", "hm", "hmm", "eh", "öh", "mmh", "halt", "naja", "sozusagen", "mit", "für", "von", "zu", "zum", "zur", "bei", "nach", "auf", "an", "in", "im", "über", "um", "ohne", "der", "die", "das", "ein", "eine", "einen", "einem", "einer", "den", "dem", "des", "mein", "meine", "meinen", "ich", "du", "wir", "wie", "was", "wo", "wer", "wann", "warum", "wohin", "welche", "welcher", "and", "but", "or", "because", "that", "so", "if", "then", "uh", "er", "the", "a", "to", "of", "with", "for", "about", "like", "my", "i", "we", "you", "what", "how", "where", "when", "why", "aur", "lekin", "kyunki", "ki", "toh", "matlab", "ya", "se", "ko", "ka", "ke",
    ]

    /// Das letzte Wort des Textes, kleingeschrieben und ohne Satzzeichen.
    static func lastWord(_ text: String) -> String {
        let words = text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return words.last.map(String.init) ?? ""
    }

    /// Klingt der Satz unfertig? Endet auf Bindewort/Zögern/Komma/Gedankenstrich/Auslassung.
    static func looksOpen(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        if let last = t.last, ",;:-–—…".contains(last) || t.hasSuffix("...") { return true }
        if let last = t.last, "?!.".contains(last) { return false }
        return openEndings.contains(lastWord(t))
    }

    /// Klingt der Satz abgeschlossen (Satzzeichen oder typische Fragenform mit mehreren Wörtern)?
    static func looksClosed(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = t.last else { return false }
        return "?!.".contains(last) && !t.hasSuffix("...")
    }

    /// Wie lange Stille nach dem Ende der Sprache abgewartet wird, bevor abgeschickt wird.
    /// Im Folgefenster (ohne Weckwort) etwas großzügiger: dort fällt man leichter ins Zögern.
    static let followUpExtra: TimeInterval = 0.3

    static func requiredSilence(for transcript: String, followUp: Bool = false) -> TimeInterval {
        let base: TimeInterval
        if looksOpen(transcript) { base = openSilence }
        else if looksClosed(transcript) { base = closedSilence }
        else { base = normalSilence }
        return followUp ? base + followUpExtra : base
    }

    /// Wartezeit ab dem Moment, in dem die Stimmerkennung "Ende" meldet (sie hat schon `vadHysteresis` gewartet).
    static func delayAfterVADEnd(for transcript: String, followUp: Bool = false) -> TimeInterval {
        max(0.2, requiredSilence(for: transcript, followUp: followUp) - vadHysteresis)
    }

    /// Wartezeit ab dem letzten Teilergebnis, wenn nur Text zur Verfügung steht.
    static func delayAfterLastPartial(for transcript: String, followUp: Bool = false) -> TimeInterval {
        requiredSilence(for: transcript, followUp: followUp) + transcriptOnlyExtra
    }

    /// Reicht das Gesprochene für eine Äußerung? (Dauer in Sekunden, Text darf leer sein, wenn Whisper übernimmt.)
    static func isLongEnough(speechSeconds: TimeInterval, transcript: String) -> Bool {
        speechSeconds >= minSpeechSeconds || transcript.trimmingCharacters(in: .whitespaces).count >= 3
    }

    /// Text aus früheren Erkennungsläufen derselben Äußerung plus dem laufenden Teilergebnis.
    static func merge(prefix: String, current: String) -> String {
        let p = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        let c = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.isEmpty { return c }
        if c.isEmpty { return p }
        return p + " " + c
    }

    /// Antwort des Brain-Whisper bewerten. `failed` = Brain nicht erreichbar (dann hilft Apples Text).
    enum Verdict: Equatable {
        case use(String)
        case silent          // Brain hörte nichts: nichts tun, nichts antworten
        case fallback        // Brain ausgefallen: Apples Text verwenden
    }

    static func verdict(text: String?, noSpeech: Bool, confidence: Double?, failed: Bool) -> Verdict {
        if failed { return .fallback }
        let t = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if noSpeech || t.isEmpty { return .silent }
        if let c = confidence, c < 0.15, t.count < 6 { return .silent }
        return .use(t)
    }
}
