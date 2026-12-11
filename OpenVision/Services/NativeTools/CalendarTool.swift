// OpenVision - CalendarTool.swift
import Foundation
import EventKit

/// Read the calendar (today / upcoming) or add an event.
struct CalendarTool: NativeTool {
    let name = "calendar"
    let description = "Read, add, find, change or delete calendar events. action 'today' lists today's events, 'upcoming' the next 7 days, 'day' the events of date (YYYY-MM-DD, days = number of days), 'find' searches by title, 'add' creates an event, 'delete' and 'update' act on the one event matching title (optionally with date). With several matches nothing is changed and the answer starts with 'Mehrere Treffer:'."
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "action": ["type": "string", "description": "today, upcoming, day, find, add, delete or update"],
            "date": ["type": "string", "description": "YYYY-MM-DD, for day/find/delete/update (default: next 90 days for find/delete/update)"],
            "days": ["type": "integer", "description": "Number of days from date (day/find), default 1"],
            "only_if_unique": ["type": "boolean", "description": "find: report 'Mehrere Treffer' instead of listing when several match"],
            "exact": ["type": "boolean", "description": "title is exactly one of the lines from an earlier 'Mehrere Treffer' answer"],
            "new_title": ["type": "string", "description": "update: new title"],
            "new_date": ["type": "string", "description": "update: new date YYYY-MM-DD"],
            "new_hour": ["type": "integer", "description": "update: new start hour 0-23"],
            "new_minute": ["type": "integer", "description": "update: new start minute 0-59"],
            "title": ["type": "string", "description": "Event title (for add)"],
            "hour": ["type": "integer", "description": "For add at a clock time like '3pm': the hour in 24-hour form (0-23). USE THIS for any specific time of day — do not compute minutes yourself."],
            "minute": ["type": "integer", "description": "Minute 0-59 (with hour). Default 0."],
            "day_offset": ["type": "integer", "description": "With hour: 0=today, 1=tomorrow, 2=in two days. Default 0."],
            "minutes_from_now": ["type": "integer", "description": "For add: start this many minutes from now. USE ONLY for 'in N minutes / from now', never for a clock time."],
            "start_iso8601": ["type": "string", "description": "For add: an absolute start time in ISO 8601. Last resort only."],
            "duration_minutes": ["type": "integer", "description": "Length in minutes (for add, default 30)"]
        ],
        "required": ["action"]
    ]

    func execute(args: [String: Any]) async throws -> String {
        let action = (args["action"] as? String ?? "today").lowercased()
        let store = EKEventStore()
        let granted: Bool
        if #available(iOS 17.0, *) {
            granted = (try? await store.requestFullAccessToEvents()) ?? false
        } else {
            granted = (try? await store.requestAccess(to: .event)) ?? false
        }
        guard granted else { return "I need Calendar access — enable it in Settings, then ask again." }

        if ["day", "find", "delete", "update"].contains(action) {
            return try Self.manage(action, args: args, store: store)
        }

        if action == "add" {
            guard let title = (args["title"] as? String)?.trimmingCharacters(in: .whitespaces), !title.isEmpty else {
                return "What should I call the event?"
            }
            // The tool resolves the time (clock time / relative / ISO) so the model never does date math.
            guard let start = NativeToolSupport.resolveDate(from: args) else {
                return "When should the event start?"
            }
            NSLog("[Calendar] add event at %@", "\(start)")
            guard let calendar = store.defaultCalendarForNewEvents else {
                return "I couldn't find a default calendar to add to. Check that a writable calendar is set in the Calendar app."
            }
            let minutes = NativeToolSupport.int(args["duration_minutes"]) ?? 30
            let event = EKEvent(eventStore: store)
            event.title = title
            event.startDate = start
            event.endDate = start.addingTimeInterval(TimeInterval(minutes * 60))
            event.calendar = calendar
            try store.save(event, span: .thisEvent)
            NSLog("[Calendar] saved event at %@ to calendar '%@'", "\(start)", calendar.title)
            return "Added \"\(title)\" \(NativeToolSupport.friendly(start)) to \(calendar.title)."
        }

        // Read: today or upcoming.
        let now = Date()
        let cal = Calendar.current
        let end: Date = action == "upcoming"
            ? (cal.date(byAdding: .day, value: 7, to: now) ?? now)
            : (cal.date(bySettingHour: 23, minute: 59, second: 59, of: now) ?? now)
        let predicate = store.predicateForEvents(withStart: now, end: end, calendars: nil)
        let events = store.events(matching: predicate).sorted { $0.startDate < $1.startDate }
        guard !events.isEmpty else {
            return action == "upcoming" ? "Nothing on your calendar this week." : "Nothing left on your calendar today."
        }
        let list = events.prefix(5).map { "\($0.title ?? "event") \(NativeToolSupport.friendly($0.startDate))" }
            .joined(separator: "; ")
        return "\(events.count) event\(events.count == 1 ? "" : "s"): \(list)."
    }

    /// day / find / delete / update. Mehrere Treffer: nur Liste, nichts wird geändert.
    private static func manage(_ action: String, args: [String: Any], store: EKEventStore) throws -> String {
        let cal = Calendar.current
        let rawDate = (args["date"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        let day = CalendarLogic.parseDay(rawDate, calendar: cal)
        if !rawDate.isEmpty && day == nil { return "Das Datum verstehe ich nicht." }
        let r = CalendarLogic.range(day: day, days: NativeToolSupport.int(args["days"]), now: Date(), calendar: cal)
        let events = store.events(matching: store.predicateForEvents(withStart: r.start, end: r.end, calendars: nil))
            .sorted { $0.startDate < $1.startDate }
        let entries: [(title: String, line: String)] = events.map { (title: $0.title ?? "", line: CalendarLogic.line(title: $0.title ?? "event", start: $0.startDate, calendar: cal)) }
        let title = (args["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        if action == "day" {
            guard !events.isEmpty else { return day == nil ? "Nothing on your calendar." : "Nichts im Kalender an diesem Tag." }
            return "\(events.count) Termin\(events.count == 1 ? "" : "e"): " + entries.prefix(8).map { $0.line }.joined(separator: "; ") + "."
        }
        if action != "find" && title.isEmpty { return "Welchen Termin meinst du?" }
        let hits = CalendarLogic.select(entries, query: title, exact: DeviceLogic.flag(args["exact"]))
        guard !hits.isEmpty else { return CalendarLogic.notFound }
        if action == "find" {
            let lines = hits.prefix(8).map { entries[$0].line }
            if hits.count > 1 && DeviceLogic.flag(args["only_if_unique"]) { return DeviceLogic.multiple(lines) }
            return "\(hits.count) Treffer: " + lines.joined(separator: "; ") + "."
        }
        guard hits.count == 1 else { return DeviceLogic.multiple(hits.prefix(8).map { entries[$0].line }) }

        let event = events[hits[0]]
        guard event.calendar.allowsContentModifications else { return "Dieser Kalender ist schreibgeschützt." }
        if action == "delete" {
            try store.remove(event, span: .thisEvent, commit: true)
            return "Gelöscht: \(entries[hits[0]].line)."
        }
        let newTitle = (args["new_title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let start = CalendarLogic.newStart(old: event.startDate, newDate: args["new_date"] as? String,
                                           hour: NativeToolSupport.int(args["new_hour"]), minute: NativeToolSupport.int(args["new_minute"]), calendar: cal)
        guard !newTitle.isEmpty || start != nil else { return "Was soll ich ändern?" }
        if !newTitle.isEmpty { event.title = newTitle }
        if let start {
            let length = event.endDate.timeIntervalSince(event.startDate)
            event.startDate = start
            event.endDate = start.addingTimeInterval(length)
        }
        try store.save(event, span: .thisEvent, commit: true)
        return "Geändert: \(CalendarLogic.line(title: event.title ?? "event", start: event.startDate, calendar: cal))."
    }
}
