// Nova - MusicTool.swift
// Musik abspielen: "Spiele Wonderful Dream auf Spotify".
// Weg 1: Ist unter Geräte ein Kurzbefehl eingetragen, läuft er mit dem Suchtext als Eingabe
//        (shortcuts://run-shortcut), damit er die Wiedergabe selbst starten kann.
// Weg 2: Sonst öffnet die App die Suche in Spotify (spotify:search:…) oder Apple Music. iOS erlaubt keinen
//        Autoplay über ein URL-Schema, der Treffer muss einmal angetippt werden.

import Foundation
import UIKit

struct MusicTool: NativeTool {
    static let shortcutKey = "musicShortcut"

    let name = "play_music"
    let description = "Play music on the phone, e.g. 'Wonderful Dream'. service is spotify (default) or apple_music."
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "query": ["type": "string", "description": "Song, artist or playlist to play"],
            "service": ["type": "string", "description": "spotify (default) or apple_music"]
        ],
        "required": ["query"]
    ]

    func execute(args: [String: Any]) async throws -> String {
        let query = (args["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return "Was soll ich spielen?" }
        let service = (args["service"] as? String ?? "spotify").lowercased()
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+#?"))) ?? query

        let shortcut = (UserDefaults.standard.string(forKey: Self.shortcutKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !shortcut.isEmpty {
            let name = shortcut.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+#?"))) ?? shortcut
            if let url = URL(string: "shortcuts://run-shortcut?name=\(name)&input=text&text=\(encoded)"), await Self.open(url) {
                return "Ich starte deinen Kurzbefehl \(shortcut) mit \(query)."
            }
        }

        let isApple = service.contains("apple")
        let native = isApple ? "music://music.apple.com/search?term=\(encoded)" : "spotify:search:\(encoded)"
        let web = isApple ? "https://music.apple.com/search?term=\(encoded)" : "https://open.spotify.com/search/\(encoded)"
        let label = isApple ? "Apple Music" : "Spotify"
        for candidate in [native, web] {
            if let url = URL(string: candidate), await Self.open(url) {
                return "Ich habe \(label) mit der Suche nach \(query) geöffnet. Tippe auf den Treffer, dann spielt es."
            }
        }
        return "\(label) ließ sich nicht öffnen. Ist die App installiert?"
    }

    @MainActor
    private static func open(_ url: URL) async -> Bool {
        await UIApplication.shared.open(url)
    }
}
