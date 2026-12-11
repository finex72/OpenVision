// Nova - ParityAlarmReminderTools.swift
// Echter Wecker (AlarmKit, iOS 26) und Erinnerungen lesen/abhaken/löschen (EventKit).
// Auf älterem iOS gibt es keinen App-Wecker: dann ehrlich eine Erinnerung statt Wecker.

import Foundation
import EventKit
import SwiftUI
#if canImport(AlarmKit)
import AlarmKit
#endif

#if canImport(AlarmKit)
@available(iOS 26.0, *)
struct NovaAlarmMetadata: AlarmMetadata {}

@available(iOS 26.0, *)
enum ParityAlarmKit {
    static func schedule(at date: Date, label: String) async throws -> Bool {
        guard try await AlarmManager.shared.requestAuthorization() == .authorized else { return false }
        let stop = AlarmButton(text: "Stopp", textColor: .white, systemImageName: "stop.circle")
        let alert = AlarmPresentation.Alert(title: LocalizedStringResource(stringLiteral: label), stopButton: stop)
        let attributes = AlarmAttributes<NovaAlarmMetadata>(presentation: AlarmPresentation(alert: alert), tintColor: .orange)
        let config = AlarmManager.AlarmConfiguration.alarm(schedule: Alarm.Schedule.fixed(date), attributes: attributes)
        _ = try await AlarmManager.shared.schedule(id: UUID(), configuration: config)
        return true
    }

    static func upcoming() throws -> [Date] {
        try AlarmManager.shared.alarms.compactMap { alarm -> Date? in
            if case .fixed(let d)? = alarm.schedule { return d }
            return nil
        }.sorted()
    }

    static func cancelAll() throws -> Int {
        let all = try AlarmManager.shared.alarms
        for a in all { try AlarmManager.shared.cancel(id: a.id) }
        return all.count
    }
}
#endif

struct ParityAlarmTool: NativeTool {
    let name = "alarm"
    let description = "Set a real alarm clock that rings even when the phone is silent (action set), list the alarms (list) or cancel all of them (cancel_all). For set give hour (0-23), minute and day_offset (0 today, 1 tomorrow) or minutes_from_now."
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "action": ["type": "string", "description": "set, list or cancel_all"],
            "hour": ["type": "integer", "description": "Hour 0-23 for a clock time"],
            "minute": ["type": "integer", "description": "Minute 0-59"],
            "day_offset": ["type": "integer", "description": "0 today, 1 tomorrow"],
            "minutes_from_now": ["type": "integer", "description": "Only for 'in N minutes'"],
            "label": ["type": "string", "description": "Name shown on the alarm"]
        ],
        "required": ["action"]
    ]

    func execute(args: [String: Any]) async throws -> String {
        let action = (args["action"] as? String ?? "set").lowercased()
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            switch action {
            case "list":
                let times = try ParityAlarmKit.upcoming()
                if times.isEmpty { return "Es ist kein Wecker gestellt." }
                return "Gestellt: " + times.map { ParityLogic.whenText($0) }.joined(separator: ", ") + "."
            case "cancel_all":
                let n = try ParityAlarmKit.cancelAll()
                return n == 0 ? "Es war kein Wecker gestellt." : "\(n) Wecker gelöscht."
            default:
                guard let date = NativeToolSupport.resolveDate(from: args) else { return "Für wann soll der Wecker klingeln?" }
                let label = (args["label"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Wecker"
                do {
                    if try await ParityAlarmKit.schedule(at: date, label: label) {
                        return "Wecker gestellt für \(ParityLogic.whenText(date))."
                    }
                    return "Ich darf keine Wecker stellen. Erlaube es in den iPhone-Einstellungen unter Nova."
                } catch {
                    return "Der Wecker ließ sich nicht stellen: \(error.localizedDescription)"
                }
            }
        }
        #endif
        guard action == "set" else { return "Wecker verwalten kann ich erst ab iOS 26." }
        var a = args
        a["title"] = "Wecker"
        a["alarm"] = true   // Ersatzpfad in ReminderTool: wiederholter Weckruf statt stiller Erinnerung
        a["loud"] = true
        let r = try await ReminderTool().execute(args: a)
        return "Einen echten Wecker kann ich auf diesem iOS nicht stellen. \(r)"
    }
}

struct ParityRemindersTool: NativeTool {
    let name = "reminders"
    let description = "Read the open Apple Reminders aloud (action list), mark one as done (complete) or delete one (delete, with title)."
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "action": ["type": "string", "description": "list, complete or delete"],
            "title": ["type": "string", "description": "Part of the reminder's title (complete/delete)"]
        ],
        "required": ["action"]
    ]

    func execute(args: [String: Any]) async throws -> String {
        let store = EKEventStore()
        let granted: Bool
        if #available(iOS 17.0, *) {
            granted = (try? await store.requestFullAccessToReminders()) ?? false
        } else {
            granted = (try? await store.requestAccess(to: .reminder)) ?? false
        }
        guard granted else { return "Ich darf nicht auf Erinnerungen zugreifen. Erlaube es in den iPhone-Einstellungen." }
        let open: [EKReminder] = await withCheckedContinuation { cont in
            let p = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
            store.fetchReminders(matching: p) { cont.resume(returning: $0 ?? []) }
        }
        let action = (args["action"] as? String ?? "list").lowercased()
        if action == "list" {
            if open.isEmpty { return "Es ist nichts offen." }
            let titles = open.prefix(8).map { $0.title ?? "ohne Titel" }
            return "Offen \(open.count == 1 ? "ist" : "sind") \(open.count): " + titles.joined(separator: ", ") + (open.count > 8 ? " und weitere." : ".")
        }
        let wanted = (args["title"] as? String ?? "").lowercased().trimmingCharacters(in: .whitespaces)
        guard !wanted.isEmpty else { return "Welche Erinnerung?" }
        let hits = open.filter { ($0.title ?? "").lowercased().contains(wanted) }
        guard hits.count == 1, let hit = hits.first else {
            return hits.isEmpty ? "Ich finde keine offene Erinnerung zu \(wanted)."
                                : "Das passt auf mehrere: " + hits.prefix(5).map { $0.title ?? "" }.joined(separator: ", ") + ". Welche?"
        }
        let title = hit.title ?? wanted
        if action == "delete" {
            try store.remove(hit, commit: true)
            return "Erinnerung \(title) gelöscht."
        }
        hit.isCompleted = true
        try store.save(hit, commit: true)
        return "Erinnerung \(title) abgehakt."
    }
}

/// Alle Parität-Werkzeuge; in NativeToolRegistry mit einer Zeile eingehängt.
enum ParityTools {
    static var all: [NativeTool] {
        [ParityAlarmTool(), ParityMessageTool(), ParityNavigateTool(), ParityDeviceTool(), ParityOpenAppTool(), ParityShortcutTool(),
         ParityContactInfoTool(), ParityPhotosTool(), ParityFaceTimeTool(), ParityRemindersTool()]
    }
}
