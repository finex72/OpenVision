// Nova - CallTool.swift
// Anrufen: Name aus den Kontakten oder eine Nummer. Die App öffnet tel:, iOS fragt vor dem Wählen noch einmal nach.

import Foundation
import UIKit

struct CallTool: NativeTool {
    let name = "call"
    let description = "Call someone. contact_or_number is a name from the user's contacts or a number; if the user said digits, also pass them as phone_number. The phone opens its dialer and asks the user to confirm."
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "contact_or_number": ["type": "string", "description": "Contact name or phone number"],
            "phone_number": ["type": "string", "description": "Digits the user spoke, if any"]
        ],
        "required": ["contact_or_number"]
    ]

    func execute(args: [String: Any]) async throws -> String {
        let query = (args["contact_or_number"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let spoken = (args["phone_number"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var number = Self.dialable(spoken)
        if number.isEmpty { number = Self.dialable(query) }
        var label = query
        if number.isEmpty {
            guard !query.isEmpty else { return "Wen soll ich anrufen?" }
            let r = await ParityContacts.resolve(query)   // eine gemeinsame Kontaktsuche für Anrufen, Nachricht, FaceTime
            if let e = r.error { return e }
            label = r.name
            number = Self.dialable(r.number)
        }
        guard !number.isEmpty, let url = URL(string: "tel:" + number) else { return "Mit dieser Nummer kann ich nichts anfangen." }
        let ok = await Self.dial(url)
        return ok ? "Ich wähle \(label.isEmpty ? number : label). Bestätige den Anruf auf dem Bildschirm."
                  : "Das iPhone hat das Wählen nicht erlaubt."
    }

    /// Keeps digits and a leading plus; empty if the text is not a phone number.
    static func dialable(_ text: String) -> String {
        let allowed = text.filter { $0.isNumber || $0 == "+" || $0 == " " || $0 == "-" || $0 == "(" || $0 == ")" || $0 == "/" }
        guard allowed.count == text.count, text.contains(where: { $0.isNumber }) else { return "" }
        var out = ""
        for ch in text {
            if ch.isNumber { out.append(ch) } else if ch == "+" && out.isEmpty { out.append(ch) }
        }
        return out.filter { $0.isNumber }.count >= 3 ? out : ""
    }

    @MainActor
    private static func dial(_ url: URL) async -> Bool {
        await UIApplication.shared.open(url)
    }
}
