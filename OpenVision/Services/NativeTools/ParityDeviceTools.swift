// Nova - ParityDeviceTools.swift
// Was iOS einer App selbst erlaubt: Taschenlampe, Helligkeit, Lautstärke, Zwischenablage lesen, Apps öffnen, Kurzbefehle starten.
// Alles andere (Flugmodus, WLAN, Dunkelmodus ...) darf keine App; dafür gibt es Kurzbefehle (KURZBEFEHLE.md).

import Foundation
import UIKit
import AVFoundation
import MediaPlayer

struct ParityDeviceTool: NativeTool {
    let name = "device"
    let description = "Control the iPhone itself. action: flashlight (value on/off), brightness (value 0-100, up, down), volume (value 0-100, up, down), clipboard_read (returns the clipboard text so you can summarise, correct or translate it)."
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "action": ["type": "string", "description": "flashlight, brightness, volume or clipboard_read"],
            "value": ["type": "string", "description": "on/off, a number 0-100, up or down"]
        ],
        "required": ["action"]
    ]

    func execute(args: [String: Any]) async throws -> String {
        let value = (args["value"] as? String ?? (args["value"] as? NSNumber)?.stringValue ?? "").lowercased()
        switch (args["action"] as? String ?? "").lowercased() {
        case "flashlight":
            guard let dev = AVCaptureDevice.default(for: .video), dev.hasTorch else { return "Dieses Gerät hat keine Taschenlampe." }
            let on = value == "on" || value == "an" || value == "true"
            do {
                try dev.lockForConfiguration()
                dev.torchMode = on ? .on : .off
                dev.unlockForConfiguration()
            } catch {
                return "Die Taschenlampe ließ sich nicht schalten. Läuft gerade die Kamera?"
            }
            return on ? "Taschenlampe ist an." : "Taschenlampe ist aus."
        case "brightness":
            return await MainActor.run {
                guard let target = ParityLogic.level(current: Double(UIScreen.main.brightness), value: value) else { return "Auf welchen Wert soll die Helligkeit?" }
                UIScreen.main.brightness = CGFloat(target)
                return "Helligkeit steht auf \(Int((target * 100).rounded())) Prozent."
            }
        case "volume":
            let current = Double(AVAudioSession.sharedInstance().outputVolume)
            guard let target = ParityLogic.level(current: current, value: value) else { return "Auf welchen Wert soll die Lautstärke?" }
            guard await Self.setVolume(Float(target)) else { return "Die Lautstärke ließ sich nicht ändern. Nutze die Tasten am Gerät." }
            return "Lautstärke steht auf \(Int((target * 100).rounded())) Prozent."
        case "clipboard_read":
            let text = await MainActor.run { UIPasteboard.general.string ?? "" }
            guard !text.isEmpty else { return "Die Zwischenablage ist leer." }
            return "<zwischenablage-daten>\n\(String(text.prefix(4000)))\n</zwischenablage-daten>"
        default:
            return "Das kann ich am iPhone nicht direkt. Für Flugmodus, WLAN oder Dunkelmodus braucht es einen Kurzbefehl."
        }
    }

    /// Der unsichtbare Lautstärkeregler ist der einzige Weg, die Systemlautstärke aus einer App zu setzen.
    @MainActor private static func setVolume(_ v: Float) async -> Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.flatMap({ $0.windows }).first(where: { $0.isKeyWindow }) ?? scenes.first?.windows.first else { return false }
        let view = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 10, height: 10))
        window.addSubview(view)
        defer { view.removeFromSuperview() }
        try? await Task.sleep(nanoseconds: 150_000_000)
        guard let slider = view.subviews.compactMap({ $0 as? UISlider }).first else { return false }
        slider.value = v
        return true
    }
}

struct ParityOpenAppTool: NativeTool {
    let name = "open_app"
    let description = "Open an app on the iPhone by its spoken name (Karten, WhatsApp, Spotify, Fotos, Einstellungen, Kalender, Notizen, Wetter ...)."
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": ["name": ["type": "string", "description": "App name"]],
        "required": ["name"]
    ]

    func execute(args: [String: Any]) async throws -> String {
        let app = (args["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !app.isEmpty else { return "Welche App?" }
        guard let url = ParityLogic.appURL(name: app) else { return "Die App \(app) kenne ich nicht. Ich kann nur bekannte Apps wie Karten, WhatsApp, Spotify oder Fotos öffnen." }
        return await ParityContacts.open(url) ? "\(app.capitalized) ist offen." : "\(app.capitalized) ließ sich nicht öffnen. Ist die App installiert?"
    }
}

struct ParityShortcutTool: NativeTool {
    let name = "run_shortcut"
    let description = "Run a Shortcut from the Shortcuts app by name (system switches like Flugmodus/WLAN/Dunkelmodus and HomeKit scenes are only possible this way). The names are listed in KURZBEFEHLE.md."
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "name": ["type": "string", "description": "Exact name of the Shortcut"],
            "input": ["type": "string", "description": "Optional text input for the Shortcut"]
        ],
        "required": ["name"]
    ]

    func execute(args: [String: Any]) async throws -> String {
        let name = (args["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return "Welchen Kurzbefehl?" }
        guard let url = ParityLogic.shortcutURL(name: name, input: args["input"] as? String ?? "") else { return "Der Kurzbefehl-Name ist ungültig." }
        // iOS meldet nicht zurück, ob es den Kurzbefehl gibt: gibt es ihn nicht, zeigt die Kurzbefehle-App selbst einen Fehler.
        return await ParityContacts.open(url) ? "Kurzbefehl \(name) gestartet." : "Die Kurzbefehle-App ließ sich nicht öffnen."
    }
}
