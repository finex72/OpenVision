// Nova - MusicPlayer.swift
// Spielt den Audio-Link, den das Gehirn für eine Musikanfrage liefert (AVPlayer, läuft im
// Hintergrund weiter, auch über die Brille, wenn sie das Audiogerät ist). Die Audio-Sitzung gehört
// AudioSessionManager; hier wird sie nicht umgestellt.

import AVFoundation
import Foundation

enum MusicLookup: Equatable {
    case found(MusicLogic.Track)
    case notFound          // Gehirn antwortet, hat aber nichts
    case unavailable       // Endpunkt fehlt, 503, offline, Zeitüberschreitung
}

extension NovaAPI {
    /// GET /nova/api/music/url?q=… -> {title, artist, url}
    func musicLookup(query: String) async -> MusicLookup {
        var comps = URLComponents(string: base + "/nova/api/music/url")
        comps?.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = comps?.url else { return .unavailable }
        var req = URLRequest(url: url, timeoutInterval: 25)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              let http = response as? HTTPURLResponse else { return .unavailable }
        switch http.statusCode {
        case 200...299:
            guard let json = try? JSONSerialization.jsonObject(with: data),
                  let track = MusicLogic.parseTrack(json) else { return .notFound }
            return .found(track)
        case 404:
            // FastAPI antwortet auf eine fehlende Route mit {"detail":"Not Found"}: dann gibt es den Endpunkt noch nicht.
            let detail = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["detail"] as? String
            return detail == "Not Found" ? .unavailable : .notFound
        default: return .unavailable
        }
    }
}

@MainActor
final class MusicPlayer {
    static let shared = MusicPlayer()

    private let player = AVPlayer()
    var isActive: Bool { player.currentItem != nil }

    /// Lautstärke, die der Nutzer gewählt hat; die Leiser-Stufe beim Sprechen (Ducking) liegt darunter.
    private var baseVolume: Float = 1
    private var ducked = false
    private func applyVolume() { player.volume = baseVolume * (ducked ? MusicLogic.duckFactor : 1) }

    /// Nova spricht oder hört zu: Musik leiser, danach wieder auf die gewählte Lautstärke.
    func duck(_ on: Bool) {
        guard ducked != on else { return }
        ducked = on
        applyVolume()
    }

    /// Link abspielen. Antwortet erst, wenn klar ist, ob es startet (höchstens ~4 s), und liefert
    /// false, wenn die Datei nicht abspielbar ist.
    func play(_ track: MusicLogic.Track, api: NovaAPI) async -> Bool {
        let resolved = track.url.hasPrefix("/") ? api.base + track.url : track.url
        guard let url = URL(string: resolved) else { return false }
        // Links auf das Gehirn selbst brauchen den Token; fremde Links bekommen ihn nie.
        let ownHost = url.host != nil && url.host == URL(string: api.base)?.host
        let asset = ownHost
            ? AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": ["Authorization": "Bearer \(api.token)"]])
            : AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        player.replaceCurrentItem(with: item)
        applyVolume()
        player.play()
        for _ in 0..<40 {   // 4 s
            switch item.status {
            case .readyToPlay: return true
            case .failed:
                NSLog("[Musik] nicht abspielbar: %@", item.error?.localizedDescription ?? "?")
                player.replaceCurrentItem(with: nil)
                return false
            default: try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        return true   // lädt noch (langsame Verbindung): Wiedergabe beginnt von selbst
    }

    /// Steuerung. Gibt den kurzen deutschen Satz für das Gehirn zurück.
    func control(_ action: MusicLogic.Action) -> String {
        guard isActive else { return "Es läuft gerade keine Musik." }
        switch action {
        case .pause: player.pause(); return "Pausiert."
        case .resume, .play: player.play(); return "Weiter."
        case .stop: player.pause(); player.replaceCurrentItem(with: nil); return "Musik aus."
        case .louder:
            guard let v = MusicLogic.volume(baseVolume, louder: true) else {
                return "Lauter geht nicht, stell die Lautstärke am Handy höher."
            }
            baseVolume = v; applyVolume(); return "Lauter."
        case .quieter:
            guard let v = MusicLogic.volume(baseVolume, louder: false) else { return "Leiser geht nicht." }
            baseVolume = v; applyVolume(); return "Leiser."
        }
    }
}
