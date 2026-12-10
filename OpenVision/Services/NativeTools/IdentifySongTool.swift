// Nova - IdentifySongTool.swift
// Song erkennen: ein paar Sekunden Audio aufnehmen und ans Gehirn schicken (POST /nova/api/audio, Dienst AudD).

import Foundation
import AVFoundation

struct IdentifySongTool: NativeTool {
    let name = "identify_song"
    let description = "Identify the song that is playing right now. The app records a few seconds of audio and sends it to the brain."
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": ["seconds": ["type": "integer", "description": "Recording length, 5 to 15 seconds (default 10)"]]
    ]

    func execute(args: [String: Any]) async throws -> String {
        let seconds = min(15, max(5, NativeToolSupport.int(args["seconds"]) ?? 10))
        guard let api = await MainActor.run(body: { NovaAPI(settings: SettingsManager.shared.settings) }) else {
            return "Das Gehirn ist nicht verbunden. Adresse und Token fehlen in den Einstellungen."
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("song-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64000
        ]
        let recorder = try AVAudioRecorder(url: url, settings: settings)
        guard recorder.record(forDuration: TimeInterval(seconds)) else {
            return "Ich konnte gerade nicht aufnehmen. Vielleicht ist das Mikrofon belegt."
        }
        try await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000 + 400_000_000)
        recorder.stop()
        let data = try Data(contentsOf: url)
        guard data.count > 2000 else { return "Die Aufnahme war leer. Halte das Handy näher an die Musik." }
        let body: [String: Any] = ["audio_b64": data.base64EncodedString(), "format": "m4a", "task": "identify_song"]
        let r = try await api.call("POST", "/audio", body: body, timeout: 45)
        if let spoken = r["spoken"] as? String, !spoken.isEmpty { return spoken }
        if let title = r["title"] as? String, let artist = r["artist"] as? String { return "Das ist \(title) von \(artist)." }
        return "Den Song habe ich nicht erkannt."
    }
}
