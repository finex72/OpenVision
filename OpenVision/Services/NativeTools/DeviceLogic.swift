// Nova - DeviceLogic.swift
// Reine Logik für Kalender-Treffer, Kontaktsuche und den lauten Weckruf (ohne iOS-Dienste, testbar).
// Getestet in DeviceLogicTests.

import Foundation

enum DeviceLogic {
    /// Groß/Klein und Akzente egal: "muller" == "Müller".
    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Antwort bei mehreren Treffern; das Brain fragt danach nach. Nichts wird geändert.
    static func multiple(_ lines: [String]) -> String { "Mehrere Treffer: " + lines.joined(separator: "; ") }

    /// Bool vom Modell: true, "true", 1, "ja".
    static func flag(_ v: Any?) -> Bool {
        if let b = v as? Bool { return b }
        if let i = v as? Int { return i != 0 }
        if let s = v as? String { return ["true", "1", "yes", "ja"].contains(s.lowercased()) }
        return false
    }
}

// MARK: Kalender

enum CalendarLogic {
    static let notFound = "Not found"
    private static let weekdays = ["So", "Mo", "Di", "Mi", "Do", "Fr", "Sa"]

    /// "2026-12-13" (auch mit Uhrzeit-Anhang) -> Tagesbeginn; nil bei Unsinn.
    static func parseDay(_ s: String?, calendar: Calendar = .current) -> Date? {
        guard let s, !s.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let p = s.trimmingCharacters(in: .whitespaces).prefix(10).split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, (1...12).contains(p[1]), (1...31).contains(p[2]) else { return nil }
        return calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }

    /// Suchfenster: mit Datum `days` Tage (Standard 1) ab dort, ohne Datum 90 Tage ab heute 0 Uhr.
    static func range(day: Date?, days: Int?, now: Date, calendar: Calendar = .current) -> (start: Date, end: Date) {
        let start = calendar.startOfDay(for: day ?? now)
        let n = min(max(days ?? (day == nil ? 90 : 1), 1), 366)
        return (start, calendar.date(byAdding: .day, value: n, to: start) ?? start.addingTimeInterval(Double(n) * 86400))
    }

    /// "Zahnarzt, So 13.12. 10:00": diese Zeile steht in "Mehrere Treffer" und kommt mit exact:true zurück.
    static func line(title: String, start: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.weekday, .day, .month, .hour, .minute], from: start)
        let wd = weekdays[((c.weekday ?? 1) - 1) % 7]
        return "\(title), \(wd) \(c.day ?? 0).\(c.month ?? 0). " + String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// Indizes der Treffer. Leere Suche = alle. exact: Titel oder ganze Zeile ist gleich, sonst Teilstring im Titel.
    static func select(_ entries: [(title: String, line: String)], query: String, exact: Bool) -> [Int] {
        let q = DeviceLogic.fold(query)
        if q.isEmpty { return Array(entries.indices) }
        return entries.indices.filter {
            let t = DeviceLogic.fold(entries[$0].title), l = DeviceLogic.fold(entries[$0].line)
            return exact ? (t == q || l == q) : (t.contains(q) || l == q)
        }
    }

    /// Neuer Start aus altem Start plus new_date/new_hour/new_minute; nil, wenn nichts zu ändern ist.
    static func newStart(old: Date, newDate: String?, hour: Int?, minute: Int?, calendar: Calendar = .current) -> Date? {
        var c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: old)
        var changed = false
        if let d = parseDay(newDate, calendar: calendar) {
            let dc = calendar.dateComponents([.year, .month, .day], from: d)
            c.year = dc.year; c.month = dc.month; c.day = dc.day
            changed = true
        }
        if let h = hour, (0...23).contains(h) {
            c.hour = h; c.minute = (minute.map { (0...59).contains($0) ? $0 : 0 }) ?? 0
            changed = true
        } else if let m = minute, (0...59).contains(m) {
            c.minute = m
            changed = true
        }
        return changed ? calendar.date(from: c) : nil
    }
}

// MARK: Kontakte

struct ContactCandidate: Equatable {
    var given = "", family = "", nickname = ""
    /// Beziehungsbezeichnungen der Karte (z. B. "Mutter"), lokalisiert; nicht die Namen der Verwandten.
    var relationLabels: [String] = []

    var fullName: String { [given, family].filter { !$0.isEmpty }.joined(separator: " ") }
}

enum ContactLogic {
    /// Beste Treffergruppe: erst gleich (voller Name, umgekehrt, Spitzname, Beziehung), sonst Teiltreffer
    /// (alle Wörter der Suche stecken in Name/Spitzname/Beziehung, ab 2 Zeichen).
    static func match(_ all: [ContactCandidate], query: String) -> [Int] {
        let q = DeviceLogic.fold(query)
        guard !q.isEmpty else { return [] }
        let exact = all.indices.filter { i in
            let c = all[i]
            let names = [c.fullName, [c.family, c.given].filter { !$0.isEmpty }.joined(separator: " "), c.nickname, c.given, c.family] + c.relationLabels
            return names.contains { !$0.isEmpty && DeviceLogic.fold($0) == q }
        }
        if !exact.isEmpty { return exact }
        guard q.count >= 2 else { return [] }
        let words = q.split(separator: " ").map(String.init)
        return all.indices.filter { i in
            let c = all[i]
            let hay = DeviceLogic.fold(([c.fullName, c.nickname] + c.relationLabels).joined(separator: " "))
            return words.allSatisfy { hay.contains($0) }
        }
    }
}

// MARK: Lauter Weckruf (Ersatz für einen echten Wecker)

enum AlarmRepeatLogic {
    static let defaultInterval = 30, defaultCount = 20

    /// Abstände in Sekunden ab `now` für alle Benachrichtigungen: erste zur Weckzeit, dann alle `interval` s.
    static func delays(first: Date, now: Date, interval: Int?, count: Int?) -> [TimeInterval] {
        let step = Double(min(max(interval ?? defaultInterval, 10), 300))
        let n = min(max(count ?? defaultCount, 1), 30)   // iOS merkt sich höchstens 64 offene Benachrichtigungen
        return (0..<n).map { max(1, first.timeIntervalSince(now) + Double($0) * step) }
    }
}
