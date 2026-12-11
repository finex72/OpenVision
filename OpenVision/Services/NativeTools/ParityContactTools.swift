// Nova - ParityContactTools.swift
// Kontakte lesen (Geburtstag, Nummer ...), Nachricht vorbereiten, FaceTime. Nichts geht ohne Tipp des Nutzers raus:
// Nachrichten öffnen nur den Entwurf, FaceTime und Anrufe fragt iOS vor dem Wählen noch einmal.
// Kontaktzugriff wird erst beim ersten Gebrauch angefragt.

import Foundation
import UIKit
import Contacts
import MessageUI

enum ParityContacts {
    enum Lookup {
        case found(CNContact), many([String]), denied, missing
    }

    static let keys: [CNKeyDescriptor] = [
        CNContactGivenNameKey as CNKeyDescriptor, CNContactFamilyNameKey as CNKeyDescriptor, CNContactNicknameKey as CNKeyDescriptor,
        CNContactPhoneNumbersKey as CNKeyDescriptor, CNContactEmailAddressesKey as CNKeyDescriptor,
        CNContactPostalAddressesKey as CNKeyDescriptor, CNContactBirthdayKey as CNKeyDescriptor,
        CNContactRelationsKey as CNKeyDescriptor
    ]

    static func display(_ c: CNContact, fallback: String) -> String {
        let n = [c.givenName, c.familyName].filter { !$0.isEmpty }.joined(separator: " ")
        return n.isEmpty ? fallback : n
    }

    /// Kontakt per Name, Teilname, Spitzname oder Beziehung (Groß/Klein egal). Mehrere verschiedene Treffer: .many(Namen).
    /// preferPhone: Karten ohne Nummer fallen weg, wenn andere Treffer eine haben (Anrufen, Nachricht).
    static func find(_ query: String, preferPhone: Bool = false) async -> Lookup {
        let store = CNContactStore()
        do {
            guard try await store.requestAccess(for: .contacts) else { return .denied }
            var all: [CNContact] = []
            try store.enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { c, _ in all.append(c) }
            let cands = all.map { c in
                ContactCandidate(given: c.givenName, family: c.familyName, nickname: c.nickname,
                                 relationLabels: c.contactRelations.compactMap { $0.label }.map { CNLabeledValue<NSString>.localizedString(forLabel: $0) })
            }
            var hits = ContactLogic.match(cands, query: query).map { all[$0] }
            if preferPhone, hits.contains(where: { !$0.phoneNumbers.isEmpty }) { hits = hits.filter { !$0.phoneNumbers.isEmpty } }
            guard let first = hits.first else { return .missing }
            var names: [String] = []
            for c in hits where !names.contains(display(c, fallback: query)) { names.append(display(c, fallback: query)) }
            return names.count > 1 ? .many(names) : .found(first)
        } catch {
            return .denied
        }
    }

    /// Mobilnummer zuerst, sonst die erste.
    static func number(of c: CNContact) -> String? {
        let mobile = c.phoneNumbers.first { ($0.label ?? "").lowercased().contains("mobile") || ($0.label ?? "").lowercased().contains("iphone") }
        return (mobile ?? c.phoneNumbers.first)?.value.stringValue
    }

    static let denied = "Ich darf nicht in deine Kontakte schauen. Erlaube es in den iPhone-Einstellungen."

    /// Name oder Nummer -> (Anzeigename, Nummer); Text nur bei Fehlern.
    static func resolve(_ who: String) async -> (name: String, number: String, error: String?) {
        let direct = CallTool.dialable(who)
        if !direct.isEmpty { return (who, direct, nil) }
        switch await find(who, preferPhone: true) {
        case .many(let names): return (who, "", DeviceLogic.multiple(names))
        case .found(let c):
            guard let n = number(of: c) else { return (display(c, fallback: who), "", "\(display(c, fallback: who)) hat keine Telefonnummer.") }
            return (display(c, fallback: who), n, nil)
        case .denied: return (who, "", denied)
        case .missing: return (who, "", "Ich habe \(who) nicht in deinen Kontakten gefunden. Nenn mir die Nummer.")
        }
    }

    @MainActor static func open(_ url: URL) async -> Bool {
        await UIApplication.shared.open(url)
    }

    @MainActor static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController ?? scene?.windows.first?.rootViewController
        while let p = top?.presentedViewController { top = p }
        return top
    }
}

struct ParityContactInfoTool: NativeTool {
    let name = "contact_info"
    let description = "Read from the user's contacts: birthday, phone, email or address of a person. field: birthday, phone, email, address, all."
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "name": ["type": "string", "description": "Contact name or nickname, e.g. Mama"],
            "field": ["type": "string", "description": "birthday, phone, email, address or all"]
        ],
        "required": ["name"]
    ]

    func execute(args: [String: Any]) async throws -> String {
        let who = (args["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !who.isEmpty else { return "Wen meinst du?" }
        let field = (args["field"] as? String ?? "birthday").lowercased()
        switch await ParityContacts.find(who) {
        case .denied: return ParityContacts.denied
        case .many(let names): return DeviceLogic.multiple(names)
        case .missing: return "Ich habe \(who) nicht in deinen Kontakten gefunden."
        case .found(let c):
            let name = ParityContacts.display(c, fallback: who)
            var parts: [String] = []
            if field == "birthday" || field == "all" {
                if let b = c.birthday { parts.append(ParityLogic.birthdayText(name: name, birthday: b, now: Date())) }
                else if field == "birthday" { return "Bei \(name) ist kein Geburtstag eingetragen." }
            }
            if field == "phone" || field == "all" {
                let nums = c.phoneNumbers.map { $0.value.stringValue }
                if !nums.isEmpty { parts.append("Nummer von \(name): " + nums.joined(separator: ", ") + ".") }
                else if field == "phone" { return "\(name) hat keine Telefonnummer." }
            }
            if field == "email" || field == "all" {
                let mails = c.emailAddresses.map { $0.value as String }
                if !mails.isEmpty { parts.append("E-Mail von \(name): " + mails.joined(separator: ", ") + ".") }
                else if field == "email" { return "\(name) hat keine E-Mail-Adresse." }
            }
            if field == "address" || field == "all" {
                let adr = c.postalAddresses.map { CNPostalAddressFormatter.string(from: $0.value, style: .mailingAddress).replacingOccurrences(of: "\n", with: ", ") }
                if !adr.isEmpty { parts.append("Adresse von \(name): " + adr.joined(separator: " und ") + ".") }
                else if field == "address" { return "Bei \(name) ist keine Adresse eingetragen." }
            }
            return parts.isEmpty ? "Dazu steht bei \(name) nichts in den Kontakten." : parts.joined(separator: " ")
        }
    }
}

/// Öffnet nur den Entwurf. Gesendet wird, wenn der Nutzer selbst auf Senden tippt.
final class ParityComposeDelegate: NSObject, MFMessageComposeViewControllerDelegate {
    static let shared = ParityComposeDelegate()
    func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
        controller.dismiss(animated: true)
    }
}

struct ParityMessageTool: NativeTool {
    let name = "message"
    let description = "Prepare a text message (SMS/iMessage or WhatsApp) to a person. Only opens the draft; the user taps Send themselves, so never say it was sent. to = contact name or number."
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "to": ["type": "string", "description": "Contact name or phone number"],
            "text": ["type": "string", "description": "The message text, in the user's own words"],
            "channel": ["type": "string", "description": "sms (default, iMessage if available) or whatsapp"]
        ],
        "required": ["to", "text"]
    ]

    func execute(args: [String: Any]) async throws -> String {
        let to = (args["to"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let text = (args["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !to.isEmpty else { return "An wen soll die Nachricht gehen?" }
        guard !text.isEmpty else { return "Was soll in der Nachricht stehen?" }
        let r = await ParityContacts.resolve(to)
        if let e = r.error { return e }
        if (args["channel"] as? String ?? "").lowercased() == "whatsapp" {
            guard let url = ParityLogic.whatsappURL(number: r.number, text: text) else { return "Mit dieser Nummer geht kein WhatsApp-Entwurf." }
            let ok = await ParityContacts.open(url)
            return ok ? "Der WhatsApp-Entwurf an \(r.name) liegt bereit. Tippe auf Senden, dann geht er raus." : "WhatsApp ließ sich nicht öffnen."
        }
        let shown = await MainActor.run { () -> Bool in
            guard MFMessageComposeViewController.canSendText(), let top = ParityContacts.topController() else { return false }
            let vc = MFMessageComposeViewController()
            vc.recipients = [r.number]
            vc.body = text
            vc.messageComposeDelegate = ParityComposeDelegate.shared
            top.present(vc, animated: true)
            return true
        }
        return shown ? "Der Entwurf an \(r.name) liegt bereit. Tippe auf Senden, dann geht er raus."
                     : "Auf diesem Gerät kann ich keine Nachricht vorbereiten."
    }
}

struct ParityFaceTimeTool: NativeTool {
    let name = "facetime"
    let description = "Start a FaceTime call (video true) or FaceTime Audio (video false) with a contact. iOS asks the user to confirm before calling."
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "contact": ["type": "string", "description": "Contact name or number"],
            "video": ["type": "string", "description": "true for video, false for audio only"]
        ],
        "required": ["contact"]
    ]

    func execute(args: [String: Any]) async throws -> String {
        let who = (args["contact"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !who.isEmpty else { return "Mit wem soll ich FaceTime starten?" }
        let r = await ParityContacts.resolve(who)
        if let e = r.error { return e }
        let video = (args["video"] as? String ?? "true").lowercased() != "false"
        guard let url = URL(string: (video ? "facetime://" : "facetime-audio://") + r.number.filter { $0.isNumber || $0 == "+" }) else {
            return "Mit dieser Nummer kann ich nichts anfangen."
        }
        let ok = await ParityContacts.open(url)
        return ok ? "Ich öffne FaceTime mit \(r.name). Bestätige den Anruf auf dem Bildschirm." : "FaceTime ließ sich nicht starten."
    }
}
