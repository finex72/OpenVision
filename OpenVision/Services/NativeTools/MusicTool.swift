// Nova - MusicTool.swift
// Musik: "Spiele Wonderful Dream", "Pause", "lauter", "Musik aus".
// Weg 1: Das Gehirn liefert einen abspielbaren Audio-Link (GET /nova/api/music/url), die App spielt ihn
//        selbst (MusicPlayer, läuft im Hintergrund, über die Brille).
// Weg 2 (nur wenn das Gehirn keine Musik liefern kann): Kurzbefehl aus den Einstellungen, danach die
//        Spotify-Suche. iOS spielt dort nichts von selbst; die Antwort sagt das ehrlich.
// Rückgabe an das Gehirn ist immer ein kurzer deutscher Satz, nie Rohtext.

import Foundation
import UIKit

struct MusicTool: NativeTool {
    static let shortcutKey = "musicShortcut"

    let name = "play_music"
    let description = "Play or control music on the phone. action: play (default, needs query), pause, resume, stop, louder, quieter. query: song, artist or playlist, e.g. 'Wonderful Dream'. Returns one short German sentence to say to the user."
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "query": ["type": "string", "description": "Song, artist or playlist to play (only for action play)"],
            "stream_url": ["type": "string", "description": "Ready audio link from the Brain (relative like /nova/api/... or absolute); played directly, no search"],
            "url": ["type": "string", "description": "Absolute Brain stream link (signed), played directly"],
            "stream_path": ["type": "string", "description": "Brain stream path relative to the Brain base URL"],
            "device": ["type": "string", "description": "phone (informational)"],
            "explicit": ["type": "boolean", "description": "The user said 'on the phone' (informational)"],
            "duration": ["type": "number", "description": "Track length in seconds (informational)"],
            "also": ["type": "string", "description": "Text the Brain appends itself (informational)"],
            "title": ["type": "string", "description": "Title belonging to stream_url (optional)"],
            "artist": ["type": "string", "description": "Artist belonging to stream_url (optional)"],
            "action": ["type": "string", "description": "play (default), pause, resume, stop, louder or quieter"],
            "service": ["type": "string", "description": "Optional: spotify or apple_music (only used if the Brain finds no audio)"]
        ],
        "required": []
    ]

    func execute(args: [String: Any]) async throws -> String {
        let query = (args["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let direct = MusicLogic.parseTrack(args)   // stream_url vom Gehirn: ohne Suche abspielen
        let action = MusicLogic.action(from: args["action"] as? String, hasQuery: !query.isEmpty || direct != nil)
        if action != .play { return await MainActor.run { MusicPlayer.shared.control(action) } }
        if let direct, let api = await MainActor.run(body: { NovaAPI(settings: SettingsManager.shared.settings) }) {
            if await MusicPlayer.shared.play(direct, api: api) { return MusicLogic.nowPlaying(direct) }
            return "Das Stück ließ sich nicht abspielen."
        }
        guard !query.isEmpty else { return "Was soll ich spielen?" }

        if let api = await MainActor.run(body: { NovaAPI(settings: SettingsManager.shared.settings) }) {
            switch await api.musicLookup(query: query) {
            case .found(let track):
                if await MusicPlayer.shared.play(track, api: api) { return MusicLogic.nowPlaying(track) }
                return "Das Stück ließ sich nicht abspielen."
            case .notFound:
                return MusicLogic.notFound
            case .unavailable:
                break   // weiter mit dem Notnagel
            }
        }
        return await Self.fallback(query: query, service: (args["service"] as? String ?? "spotify").lowercased())
    }

    /// Notnagel: Kurzbefehl, sonst Suche in Spotify/Apple Music. Ehrlich: Abspielen muss der Nutzer antippen.
    private static func fallback(query: String, service: String) async -> String {
        let allowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+#?"))
        let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) ?? query

        let shortcut = (UserDefaults.standard.string(forKey: shortcutKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !shortcut.isEmpty {
            let name = shortcut.addingPercentEncoding(withAllowedCharacters: allowed) ?? shortcut
            if let url = URL(string: "shortcuts://run-shortcut?name=\(name)&input=text&text=\(encoded)"), await open(url) {
                return "Das Gehirn liefert gerade keine Musik, ich starte deinen Kurzbefehl \(shortcut)."
            }
        }

        let isApple = service.contains("apple")
        let native = isApple ? "music://music.apple.com/search?term=\(encoded)" : "spotify:search:\(encoded)"
        let web = isApple ? "https://music.apple.com/search?term=\(encoded)" : "https://open.spotify.com/search/\(encoded)"
        let label = isApple ? "Apple Music" : "Spotify"
        for candidate in [native, web] {
            if let url = URL(string: candidate), await open(url) {
                return "Das Gehirn liefert gerade keine Musik. Ich habe \(label) mit der Suche geöffnet, tippe dort auf den Treffer."
            }
        }
        return "Musik geht gerade nicht."
    }

    @MainActor
    private static func open(_ url: URL) async -> Bool {
        await UIApplication.shared.open(url)
    }
}
