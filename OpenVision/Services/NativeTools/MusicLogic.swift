// Nova - MusicLogic.swift
// Reine Logik für die Musik: Antwort des Gehirns lesen, Aktion erkennen, kurze deutsche Sätze.
// Getestet in MusicLogicTests.

import Foundation

enum MusicLogic {
    struct Track: Equatable {
        var title: String
        var artist: String
        var url: String
    }

    enum Action: Equatable {
        case play, pause, resume, stop, louder, quieter
    }

    /// Faktor der Musiklautstärke, solange Nova spricht oder zuhört.
    static let duckFactor: Float = 0.25

    /// Antwort des Gehirns oder Werkzeugaufruf play_music: `stream_url`, sonst `url` (absolut, signiert), sonst
    /// `stream_path` (relativ zur Brain-Basis, dann mit Token). Ohne Adresse kein Treffer.
    static func parseTrack(_ any: Any) -> Track? {
        guard let d = any as? [String: Any] else { return nil }
        var found = ""
        for key in ["stream_url", "url", "stream_path"] {
            let v = (d[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !v.isEmpty { found = v; break }
        }
        guard !found.isEmpty else { return nil }
        let url = found
        let title = (d["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let artist = (d["artist"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Track(title: title, artist: artist, url: url)
    }

    /// Aus dem Werkzeug-Parameter `action` (deutsch oder englisch). Ohne Angabe: mit Suchtext spielen, sonst weiter.
    static func action(from raw: String?, hasQuery: Bool) -> Action {
        let a = (raw ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        switch a {
        case "pause", "pausieren", "anhalten", "halt": return .pause
        case "resume", "continue", "weiter", "fortsetzen", "weiterspielen", "unpause": return .resume
        case "stop", "stopp", "aus", "beenden", "ausschalten": return .stop
        case "louder", "lauter", "volume_up", "up": return .louder
        case "quieter", "leiser", "softer", "volume_down", "down": return .quieter
        case "play", "spielen", "spiele", "start": return hasQuery ? .play : .resume
        default: return hasQuery ? .play : .resume
        }
    }

    /// „Läuft: Titel von Künstler.“
    static func nowPlaying(_ t: Track) -> String {
        switch (t.title.isEmpty, t.artist.isEmpty) {
        case (false, false): return "Läuft: \(t.title) von \(t.artist)."
        case (false, true): return "Läuft: \(t.title)."
        case (true, false): return "Läuft: Musik von \(t.artist)."
        default: return "Läuft."
        }
    }

    static let notFound = "Konnte nichts finden."

    /// Neue Lautstärke (0…1) in Viertelschritten; nil, wenn sich nichts mehr ändert.
    static func volume(_ current: Float, louder: Bool) -> Float? {
        let next = max(0, min(1, (current * 4).rounded() / 4 + (louder ? 0.25 : -0.25)))
        return next == current ? nil : next
    }
}
