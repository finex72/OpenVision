// Nova - ParityLogic.swift
// Reine Logik der Siri-Parität (URLs, Zahlen, Texte): ohne iOS-Dienste, damit sie testbar bleibt.

import Foundation

enum ParityLogic {

    // MARK: Karten

    /// Apple-Karten-Route. mode: drive, walk, transit.
    static func mapsURL(destination: String, mode: String) -> URL? {
        var c = URLComponents(string: "https://maps.apple.com/")
        let flag = mode == "walk" ? "w" : mode == "transit" ? "r" : "d"
        c?.queryItems = [URLQueryItem(name: "daddr", value: destination), URLQueryItem(name: "dirflg", value: flag)]
        return c?.url
    }

    /// "etwa 25 Minuten", "etwa 1 Stunde 10 Minuten".
    static func travelText(seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        if minutes < 60 { return "etwa \(minutes) Minute\(minutes == 1 ? "" : "n")" }
        let h = minutes / 60, m = minutes % 60
        let hours = "\(h) Stunde\(h == 1 ? "" : "n")"
        return m == 0 ? "etwa \(hours)" : "etwa \(hours) \(m) Minuten"
    }

    static func distanceText(meters: Double) -> String {
        meters < 1000 ? "\(Int(meters.rounded())) Meter" : String(format: "%.1f Kilometer", meters / 1000).replacingOccurrences(of: ".", with: ",")
    }

    // MARK: Nachrichten

    /// Ziffern mit Ländervorwahl für wa.me. Eine führende 0 ohne Plus gilt als deutsche Nummer.
    static func whatsappDigits(_ number: String) -> String {
        let plus = number.trimmingCharacters(in: .whitespaces).hasPrefix("+")
        var digits = number.filter { $0.isNumber }
        if digits.hasPrefix("00") { digits.removeFirst(2) } else if !plus && digits.hasPrefix("0") { digits = "49" + digits.dropFirst() }
        return digits
    }

    static func whatsappURL(number: String, text: String) -> URL? {
        var c = URLComponents()
        c.scheme = "https"; c.host = "wa.me"; c.path = "/" + whatsappDigits(number)
        c.queryItems = [URLQueryItem(name: "text", value: text)]
        return c.url
    }

    // MARK: Kurzbefehle und Apps

    static func shortcutURL(name: String, input: String) -> URL? {
        var c = URLComponents(string: "shortcuts://run-shortcut")
        var items = [URLQueryItem(name: "name", value: name)]
        if !input.isEmpty { items += [URLQueryItem(name: "input", value: "text"), URLQueryItem(name: "text", value: input)] }
        c?.queryItems = items
        return c?.url
    }

    static let apps: [String: String] = [
        "karten": "maps://", "maps": "maps://", "safari": "x-web-search://", "mail": "message://", "nachrichten": "sms://",
        "whatsapp": "whatsapp://", "spotify": "spotify://", "youtube": "youtube://", "telegram": "tg://", "instagram": "instagram://",
        "fotos": "photos-redirect://", "kalender": "calshow://", "erinnerungen": "x-apple-reminderkit://", "notizen": "mobilenotes://",
        "wetter": "weather://", "musik": "music://", "podcasts": "podcasts://", "facetime": "facetime://", "kurzbefehle": "shortcuts://",
        "einstellungen": "App-Prefs:", "wallet": "shoebox://", "dateien": "shareddocuments://", "tiktok": "snssdk1233://", "netflix": "nflx://"
    ]

    static func appURL(name: String) -> URL? {
        guard let s = apps[name.lowercased().trimmingCharacters(in: .whitespaces)] else { return nil }
        return URL(string: s)
    }

    // MARK: Helligkeit und Lautstärke

    /// Zielwert 0...1 für "50" (Prozent), "up" oder "down" (je 25 Punkte); nil bei Unsinn.
    static func level(current: Double, value: String) -> Double? {
        let v = value.lowercased().trimmingCharacters(in: .whitespaces)
        if v == "up" { return min(1, current + 0.25) }
        if v == "down" { return max(0, current - 0.25) }
        guard let n = Double(v.replacingOccurrences(of: "%", with: "")) else { return nil }
        return min(1, max(0, n / 100))
    }

    // MARK: Zeiträume und Geburtstage

    /// Beginn des ersten und Ende des letzten Tages aus "2026-07-01" und "2026-07-31"; ohne Angabe nil (alles).
    static func dayRange(start: String, end: String, calendar: Calendar = .current) -> (Date, Date)? {
        let f = DateFormatter()
        f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        guard let s = f.date(from: start), let e = f.date(from: end.isEmpty ? start : end),
              let after = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: e)) else { return nil }
        return (calendar.startOfDay(for: s), after)
    }

    static let monthNames = ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Dezember"]

    /// "Mama hat am 3. Mai Geburtstag (in 142 Tagen) und wird 61."
    static func birthdayText(name: String, birthday: DateComponents, now: Date, calendar: Calendar = .current) -> String {
        guard let day = birthday.day, let month = birthday.month, (1...12).contains(month) else { return "Bei \(name) ist kein Geburtstag eingetragen." }
        var text = "\(name) hat am \(day). \(monthNames[month - 1]) Geburtstag"
        let today = calendar.startOfDay(for: now)
        var next = DateComponents(year: calendar.component(.year, from: today), month: month, day: day)
        if let d = calendar.date(from: next), d < today { next.year = (next.year ?? 0) + 1 }
        if let d = calendar.date(from: next), let days = calendar.dateComponents([.day], from: today, to: d).day {
            text += days == 0 ? ", und zwar heute" : days == 1 ? ", also morgen" : " (in \(days) Tagen)"
            if let year = birthday.year, year > 1604, let turns = next.year.map({ $0 - year }), turns > 0 { text += " und wird \(turns)" }
        }
        return text + "."
    }

    /// "am 10.12." oder "vom 01.07. bis 31.07." für die Antwort.
    static func periodText(start: String, end: String) -> String {
        func short(_ s: String) -> String {
            let p = s.split(separator: "-")
            return p.count == 3 ? "\(p[2]).\(p[1])." : s
        }
        if start.isEmpty { return "insgesamt" }
        return end.isEmpty || end == start ? "am \(short(start))" : "vom \(short(start)) bis \(short(end))"
    }

    /// "heute um 7:30 Uhr", "morgen um 6:00 Uhr", "am 14.12. um 9:05 Uhr".
    static func whenText(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let time = String(format: "%d:%02d Uhr", c.hour ?? 0, c.minute ?? 0)
        if calendar.isDate(date, inSameDayAs: now) { return "heute um \(time)" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) { return "morgen um \(time)" }
        let d = calendar.dateComponents([.day, .month], from: date)
        return String(format: "am %d.%d. um ", d.day ?? 0, d.month ?? 0) + time
    }
}
