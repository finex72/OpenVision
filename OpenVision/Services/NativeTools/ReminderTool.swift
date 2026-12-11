// OpenVision - ReminderTool.swift
import Foundation
import EventKit
import UserNotifications

/// Create a reminder in Apple Reminders, optionally with a due date/time.
struct ReminderTool: NativeTool {
    let name = "create_reminder"
    let description = "Create a reminder in Apple Reminders, optionally with a due time. Use for 'remind me to call mom at 5pm', 'remind me to buy milk'."
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "title": ["type": "string", "description": "What to be reminded about"],
            "hour": ["type": "integer", "description": "For a clock time like '6pm' or '9:30am': the hour in 24-hour form (0-23). USE THIS for any specific time of day — do not compute minutes yourself."],
            "minute": ["type": "integer", "description": "Minute 0-59 (with hour). Default 0."],
            "day_offset": ["type": "integer", "description": "With hour: 0=today, 1=tomorrow, 2=in two days. Default 0."],
            "minutes_from_now": ["type": "integer", "description": "Due this many minutes from now. USE ONLY for 'in N minutes / from now', never for a clock time."],
            "due_iso8601": ["type": "string", "description": "Absolute due date/time in ISO 8601. Last resort only."],
            "alarm": ["type": "boolean", "description": "true: wake-up style repeated local notification instead of a quiet reminder (needs a time). Prefer the alarm tool for real alarms."],
            "loud": ["type": "boolean", "description": "With alarm: loudest sound the phone allows"],
            "repeat_seconds": ["type": "integer", "description": "With alarm: seconds between repeats (default 30)"],
            "repeat_count": ["type": "integer", "description": "With alarm: number of rings (default 20)"]
        ],
        "required": ["title"]
    ]

    func execute(args: [String: Any]) async throws -> String {
        guard let title = (args["title"] as? String)?.trimmingCharacters(in: .whitespaces), !title.isEmpty else {
            return "What should I remind you about?"
        }
        if DeviceLogic.flag(args["alarm"]) {
            // iOS 26: echter Wecker über AlarmKit (dasselbe wie das Werkzeug "alarm"); Benachrichtigungen nur als Ersatz.
            #if canImport(AlarmKit)
            if #available(iOS 26.0, *), NativeToolSupport.resolveDate(from: args) != nil {
                var a = args
                a["label"] = title
                return try await ParityAlarmTool().execute(args: a)
            }
            #endif
            if let text = await Self.ringAlarm(title: title, args: args) { return text }
        }
        let store = EKEventStore()
        let granted: Bool
        if #available(iOS 17.0, *) {
            granted = (try? await store.requestFullAccessToReminders()) ?? false
        } else {
            granted = (try? await store.requestAccess(to: .reminder)) ?? false
        }
        guard granted else { return "I need Reminders access — enable it in Settings, then ask again." }

        let reminder = EKReminder(eventStore: store)
        reminder.title = title
        reminder.calendar = store.defaultCalendarForNewReminders()

        var whenStr = ""
        let dueDate = NativeToolSupport.resolveDate(from: args)
        if let date = dueDate {
            reminder.dueDateComponents = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: date)
            reminder.addAlarm(EKAlarm(absoluteDate: date))
            whenStr = " for \(NativeToolSupport.friendly(date))"
        }
        try store.save(reminder, commit: true)
        return "Reminder added: \(title)\(whenStr)."
    }

    /// Ersatz-Wecker: mehrere lokale Benachrichtigungen hintereinander (Standard 20 x alle 30 s). Kein echter Wecker:
    /// bei Nicht stören oder stummem Handy kann er ausbleiben. nil, wenn es nicht ging (dann normale Erinnerung).
    private static func ringAlarm(title: String, args: [String: Any]) async -> String? {
        guard let date = NativeToolSupport.resolveDate(from: args) else { return "Für wann soll der Weckruf klingeln?" }
        guard await NativeToolSupport.ensureNotificationAuth() else { return nil }
        let delays = AlarmRepeatLogic.delays(first: date, now: Date(), interval: NativeToolSupport.int(args["repeat_seconds"]),
                                             count: NativeToolSupport.int(args["repeat_count"]))
        let group = UUID().uuidString
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = "Weckruf ⏰"
        content.threadIdentifier = group
        // Kritisch (auch bei stumm) gibt es nur mit dem Apple-Entitlement; Info.plist-Schalter NovaCriticalAlerts.
        let critical = DeviceLogic.flag(args["loud"]) && (Bundle.main.object(forInfoDictionaryKey: "NovaCriticalAlerts") as? Bool ?? false)
        content.sound = critical ? UNNotificationSound.defaultCritical : UNNotificationSound.default
        do {
            for (i, delay) in delays.enumerated() {
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
                try await UNUserNotificationCenter.current().add(
                    UNNotificationRequest(identifier: "alarm-wake-\(group)-\(i)", content: content, trigger: trigger))
            }
        } catch {
            return "Der Weckruf ließ sich nicht stellen: \(error.localizedDescription)"
        }
        return "Weckruf gestellt für \(ParityLogic.whenText(date)), \(delays.count) Mal hintereinander. Das ist kein echter Wecker: Bei Nicht stören oder stummem Handy kann er ausbleiben. Antippen beendet ihn."
    }
}
