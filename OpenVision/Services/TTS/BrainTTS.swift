// Nova - BrainTTS.swift
// Natürliche Stimme vom Gehirn: POST /nova/api/tts {text, voice?, speed?} -> Audio (WAV/MP3/M4A).
//
// Läuft über CloudTTSService (satzweise, nächste Sätze werden vorab geholt, lückenlos per
// AVAudioEngine, Stopp leert die Warteschlange). Braucht ein Satz länger als `deadline` oder
// schlägt er fehl, spricht an seiner Stelle die Systemstimme (AppleFallbackSpeaker). Meldet das
// Gehirn einen Fehler (503: keine Stimme eingerichtet), bleibt die Systemstimme für kurze Zeit
// die erste Wahl, damit nicht jede Antwort erst auf den Fehler wartet.

import Foundation

@MainActor
enum BrainVoice {
    /// UserDefaults-Schlüssel der Einstellung "Stimme": "brain" (Standard) oder "system".
    nonisolated static let selectionKey = "novaVoice"
    /// Standardstimme (Entscheidung von N): "schnell" = de_DE-thorsten_emotional-medium.
    nonisolated static let defaultVoice = "schnell"
    /// Optional: Stimmenname, den das Gehirn kennt (GET /nova/api/tts/voices). Leer = Standard des Gehirns.
    nonisolated static let voiceKey = "novaBrainVoiceName"
    /// Mehr als 1,2 s für einen Satz: Systemstimme springt ein.
    nonisolated static let deadline: TimeInterval = 1.2
    /// So lange nach einem Fehler gar nicht erst beim Gehirn anfragen.
    nonisolated static let pause: TimeInterval = 30

    private(set) static var pausedUntil = Date.distantPast

    static var isSelected: Bool {
        (UserDefaults.standard.string(forKey: selectionKey) ?? "brain") != "system"
    }

    /// Wählbar und nicht gerade pausiert.
    static var isAvailable: Bool {
        NovaAPI(settings: SettingsManager.shared.settings) != nil && Date() >= pausedUntil
    }

    static func noteFailure(now: Date = Date()) {
        pausedUntil = now.addingTimeInterval(pause)
    }

    static func noteSuccess() { pausedUntil = .distantPast }
}

extension NovaAPI {
    /// Ein Satz als Audio-Clip. Wirft bei Verbindungsfehlern; Statuscodes prüft der Aufrufer.
    func ttsClip(text: String, voice: String, speed: Double? = nil, timeout: TimeInterval = 5) async throws -> (Data, URLResponse) {
        guard let url = URL(string: base + "/nova/api/tts") else { throw URLError(.badURL) }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Brain-Grenzen: text höchstens 800 Zeichen, speed 0,7 bis 1,5, format wav|mp3.
        var body: [String: Any] = ["text": String(text.prefix(800)),
                                   "voice": voice.isEmpty ? BrainVoice.defaultVoice : voice,
                                   "format": "mp3"]
        if let speed { body["speed"] = min(1.5, max(0.7, speed)) }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await URLSession.shared.data(for: req)
    }

    /// Stimmen, die das Gehirn anbietet (GET /nova/api/tts/voices). Leer bei Fehler oder 503.
    func ttsVoices() async -> [String] {
        guard let any = try? await callAny("GET", "/tts/voices") else { return [] }
        return Self.parseVoices(any)
    }

    /// Erlaubt `["a","b"]`, `{"voices":["a"]}` und `{"voices":[{"id":"a","name":"A"}]}`.
    static func parseVoices(_ any: Any) -> [String] {
        let list: [Any]
        if let a = any as? [Any] { list = a }
        else if let d = any as? [String: Any], let a = d["voices"] as? [Any] { list = a }
        else { return [] }
        return list.compactMap { item in
            if let s = item as? String { return s }
            if let d = item as? [String: Any] { return (d["id"] as? String) ?? (d["name"] as? String) }
            return nil
        }
    }
}

extension CloudVoiceProvider {
    static let brain = CloudVoiceProvider(
        name: "BrainTTS",
        isReady: { BrainVoice.isAvailable },
        selectedVoice: {
            let v = UserDefaults.standard.string(forKey: BrainVoice.voiceKey) ?? ""
            return v.isEmpty ? BrainVoice.defaultVoice : v
        },
        synthesize: { text, voice in
            guard let api = NovaAPI(settings: SettingsManager.shared.settings) else { throw URLError(.userAuthenticationRequired) }
            let result = try await api.ttsClip(text: text, voice: voice)
            if (result.1 as? HTTPURLResponse)?.statusCode == 503 { BrainVoice.noteFailure() }
            return result
        },
        deadline: BrainVoice.deadline,
        onFailure: { BrainVoice.noteFailure() },
        onSuccess: { BrainVoice.noteSuccess() }
    )
}

extension CloudTTSService {
    static let brain = CloudTTSService(provider: .brain)

    /// Dateiendung nach den ersten Bytes: das Gehirn darf WAV, MP3 oder M4A schicken.
    nonisolated static func audioExtension(for data: Data) -> String {
        let head = [UInt8](data.prefix(12))
        if head.count >= 4, head[0] == 0x52, head[1] == 0x49, head[2] == 0x46, head[3] == 0x46 { return "wav" }   // RIFF
        if head.count >= 8, head[4] == 0x66, head[5] == 0x74, head[6] == 0x79, head[7] == 0x70 { return "m4a" }   // ftyp
        if head.count >= 3, head[0] == 0x49, head[1] == 0x44, head[2] == 0x33 { return "mp3" }                   // ID3
        if head.count >= 2, head[0] == 0xFF, head[1] & 0xE0 == 0xE0 { return "mp3" }                              // Frame-Sync
        return "wav"
    }
}
