// Nova - DeviceLogicTests.swift
// Kalender-Treffer, Kontaktsuche, Weckruf-Takt und Musik-Felder des Brains.

import XCTest
@testable import OpenVision

final class DeviceLogicTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    // MARK: Kalender

    func testParseDay() {
        XCTAssertEqual(CalendarLogic.parseDay("2026-12-13", calendar: cal), date(2026, 12, 13))
        XCTAssertEqual(CalendarLogic.parseDay("2026-12-13T10:00:00", calendar: cal), date(2026, 12, 13))
        XCTAssertNil(CalendarLogic.parseDay("morgen", calendar: cal))
        XCTAssertNil(CalendarLogic.parseDay("2026-13-40", calendar: cal))
        XCTAssertNil(CalendarLogic.parseDay(nil, calendar: cal))
    }

    func testRange() {
        let now = date(2026, 12, 11, 15)
        let one = CalendarLogic.range(day: date(2026, 12, 13), days: nil, now: now, calendar: cal)
        XCTAssertEqual(one.start, date(2026, 12, 13)); XCTAssertEqual(one.end, date(2026, 12, 14))
        let open = CalendarLogic.range(day: nil, days: nil, now: now, calendar: cal)
        XCTAssertEqual(open.start, date(2026, 12, 11)); XCTAssertEqual(open.end, date(2027, 3, 11))
        XCTAssertEqual(CalendarLogic.range(day: date(2026, 12, 13), days: 3, now: now, calendar: cal).end, date(2026, 12, 16))
    }

    func testLineAndSelect() {
        let a = (title: "Zahnarzt", line: CalendarLogic.line(title: "Zahnarzt", start: date(2026, 12, 13, 10), calendar: cal))
        let b = (title: "Zahnarzt Kontrolle", line: CalendarLogic.line(title: "Zahnarzt Kontrolle", start: date(2026, 12, 13, 15, 30), calendar: cal))
        XCTAssertEqual(a.line, "Zahnarzt, So 13.12. 10:00")
        XCTAssertEqual(CalendarLogic.select([a, b], query: "zahnarzt", exact: false), [0, 1])
        XCTAssertEqual(CalendarLogic.select([a, b], query: "Zahnarzt", exact: true), [0])
        XCTAssertEqual(CalendarLogic.select([a, b], query: b.line, exact: true), [1])
        XCTAssertEqual(CalendarLogic.select([a, b], query: "Friseur", exact: false), [])
        XCTAssertEqual(CalendarLogic.select([a, b], query: "", exact: false), [0, 1])
        XCTAssertEqual(DeviceLogic.multiple([a.line, b.line]), "Mehrere Treffer: Zahnarzt, So 13.12. 10:00; Zahnarzt Kontrolle, So 13.12. 15:30")
    }

    func testNewStart() {
        let old = date(2026, 12, 13, 10, 15)
        XCTAssertEqual(CalendarLogic.newStart(old: old, newDate: "2026-12-14", hour: nil, minute: nil, calendar: cal), date(2026, 12, 14, 10, 15))
        XCTAssertEqual(CalendarLogic.newStart(old: old, newDate: nil, hour: 16, minute: nil, calendar: cal), date(2026, 12, 13, 16, 0))
        XCTAssertEqual(CalendarLogic.newStart(old: old, newDate: nil, hour: nil, minute: 45, calendar: cal), date(2026, 12, 13, 10, 45))
        XCTAssertNil(CalendarLogic.newStart(old: old, newDate: nil, hour: nil, minute: nil, calendar: cal))
        XCTAssertNil(CalendarLogic.newStart(old: old, newDate: "kaputt", hour: 99, minute: nil, calendar: cal))
    }

    func testFlag() {
        XCTAssertTrue(DeviceLogic.flag(true)); XCTAssertTrue(DeviceLogic.flag("true")); XCTAssertTrue(DeviceLogic.flag(1))
        XCTAssertFalse(DeviceLogic.flag(nil)); XCTAssertFalse(DeviceLogic.flag("false"))
    }

    // MARK: Kontakte

    private let people = [
        ContactCandidate(given: "Anna", family: "Müller", nickname: "Mama"),
        ContactCandidate(given: "Anna", family: "Schmidt"),
        ContactCandidate(given: "Jörg", family: "Weber", relationLabels: ["Vater"]),
        ContactCandidate(given: "Tom", family: "Weber")
    ]

    func testContactMatch() {
        XCTAssertEqual(ContactLogic.match(people, query: "mama"), [0])            // Spitzname, klein
        XCTAssertEqual(ContactLogic.match(people, query: "anna müller"), [0])
        XCTAssertEqual(ContactLogic.match(people, query: "Müller Anna"), [0])
        XCTAssertEqual(ContactLogic.match(people, query: "anna"), [0, 1])         // Vorname gleich: mehrere
        XCTAssertEqual(ContactLogic.match(people, query: "vater"), [2])           // Beziehung
        XCTAssertEqual(ContactLogic.match(people, query: "joerg"), [])            // ö != oe, bewusst nicht geraten
        XCTAssertEqual(ContactLogic.match(people, query: "jorg weber"), [2])      // Akzent egal, Teiltreffer
        XCTAssertEqual(ContactLogic.match(people, query: "web"), [2, 3])
        XCTAssertEqual(ContactLogic.match(people, query: "x"), [])
        XCTAssertEqual(ContactLogic.match(people, query: " "), [])
    }

    // MARK: Weckruf

    func testAlarmDelays() {
        let now = date(2026, 12, 11, 6)
        let d = AlarmRepeatLogic.delays(first: date(2026, 12, 11, 7), now: now, interval: nil, count: nil)
        XCTAssertEqual(d.count, 20)
        XCTAssertEqual(d[0], 3600); XCTAssertEqual(d[1], 3630); XCTAssertEqual(d[19], 3600 + 19 * 30)
        XCTAssertEqual(AlarmRepeatLogic.delays(first: now, now: now, interval: 1, count: 3), [1, 10, 20])   // min. 10 s Takt, min. 1 s Vorlauf
        XCTAssertEqual(AlarmRepeatLogic.delays(first: now, now: now, interval: 30, count: 500).count, 30)
    }

    // MARK: Musik-Felder des Brains

    func testParseTrackFields() {
        let both = MusicLogic.parseTrack(["url": "https://brain/nova/api/music/stream?q=x&sig=1", "stream_path": "/nova/api/music/stream?q=x", "title": "T"])
        XCTAssertEqual(both?.url, "https://brain/nova/api/music/stream?q=x&sig=1")
        XCTAssertEqual(MusicLogic.parseTrack(["stream_path": "/nova/api/music/stream?q=x", "url": ""])?.url, "/nova/api/music/stream?q=x")
        XCTAssertEqual(MusicLogic.parseTrack(["stream_url": "/a", "url": "/b"])?.url, "/a")
        XCTAssertNil(MusicLogic.parseTrack(["query": "x", "service": "url"]))
        XCTAssertEqual(MusicLogic.action(from: "pause", hasQuery: false), .pause)
        XCTAssertEqual(MusicLogic.action(from: "stop", hasQuery: true), .stop)
    }
}
