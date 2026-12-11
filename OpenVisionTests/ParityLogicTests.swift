// Nova - ParityLogicTests.swift
// Reine Logik der Siri-Parität: Karten-/WhatsApp-/Kurzbefehl-URLs, Pegel, Zeiträume, Geburtstage.

import XCTest
@testable import OpenVision

final class ParityLogicTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }

    func testMapsURLModes() {
        XCTAssertEqual(ParityLogic.mapsURL(destination: "Hamburg Hbf", mode: "drive")?.absoluteString,
                       "https://maps.apple.com/?daddr=Hamburg%20Hbf&dirflg=d")
        XCTAssertTrue(ParityLogic.mapsURL(destination: "Cuxhaven", mode: "transit")!.absoluteString.hasSuffix("dirflg=r"))
        XCTAssertTrue(ParityLogic.mapsURL(destination: "Cuxhaven", mode: "walk")!.absoluteString.hasSuffix("dirflg=w"))
    }

    func testTravelText() {
        XCTAssertEqual(ParityLogic.travelText(seconds: 25 * 60), "etwa 25 Minuten")
        XCTAssertEqual(ParityLogic.travelText(seconds: 60), "etwa 1 Minute")
        XCTAssertEqual(ParityLogic.travelText(seconds: 70 * 60), "etwa 1 Stunde 10 Minuten")
        XCTAssertEqual(ParityLogic.travelText(seconds: 2 * 3600), "etwa 2 Stunden")
        XCTAssertEqual(ParityLogic.distanceText(meters: 850), "850 Meter")
        XCTAssertEqual(ParityLogic.distanceText(meters: 18_400), "18,4 Kilometer")
    }

    func testWhatsappDigits() {
        XCTAssertEqual(ParityLogic.whatsappDigits("0171 1234567"), "491711234567")
        XCTAssertEqual(ParityLogic.whatsappDigits("+49 171 1234567"), "491711234567")
        XCTAssertEqual(ParityLogic.whatsappDigits("0049 171 1234567"), "491711234567")
        XCTAssertEqual(ParityLogic.whatsappURL(number: "0171 1", text: "Hi du")?.absoluteString, "https://wa.me/491711?text=Hi%20du")
    }

    func testShortcutURL() {
        XCTAssertEqual(ParityLogic.shortcutURL(name: "Nova WLAN Aus", input: "")?.absoluteString,
                       "shortcuts://run-shortcut?name=Nova%20WLAN%20Aus")
        XCTAssertTrue(ParityLogic.shortcutURL(name: "X", input: "hallo")!.absoluteString.contains("text=hallo"))
    }

    func testAppURL() {
        XCTAssertEqual(ParityLogic.appURL(name: "WhatsApp")?.absoluteString, "whatsapp://")
        XCTAssertNil(ParityLogic.appURL(name: "unbekannt"))
    }

    func testLevel() {
        XCTAssertEqual(ParityLogic.level(current: 0.5, value: "30")!, 0.3, accuracy: 0.001)
        XCTAssertEqual(ParityLogic.level(current: 0.5, value: "up")!, 0.75, accuracy: 0.001)
        XCTAssertEqual(ParityLogic.level(current: 0.1, value: "down")!, 0, accuracy: 0.001)
        XCTAssertEqual(ParityLogic.level(current: 0.5, value: "250")!, 1, accuracy: 0.001)
        XCTAssertNil(ParityLogic.level(current: 0.5, value: "laut"))
    }

    func testDayRange() {
        let r = ParityLogic.dayRange(start: "2026-07-01", end: "2026-07-31", calendar: cal)!
        XCTAssertEqual(cal.dateComponents([.month, .day], from: r.0).day, 1)
        XCTAssertEqual(cal.dateComponents([.month, .day], from: r.1).month, 8)  // Ende ist der Beginn des Folgetags
        XCTAssertNil(ParityLogic.dayRange(start: "", end: "", calendar: cal))
        XCTAssertNotNil(ParityLogic.dayRange(start: "2026-12-10", end: "", calendar: cal))
    }

    func testBirthdayText() {
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 10))!
        let text = ParityLogic.birthdayText(name: "Mama", birthday: DateComponents(year: 1965, month: 12, day: 13), now: now, calendar: cal)
        XCTAssertEqual(text, "Mama hat am 13. Dezember Geburtstag (in 2 Tagen) und wird 61.")
        let tomorrow = ParityLogic.birthdayText(name: "Lena", birthday: DateComponents(month: 12, day: 12), now: now, calendar: cal)
        XCTAssertEqual(tomorrow, "Lena hat am 12. Dezember Geburtstag, also morgen.")
        XCTAssertTrue(ParityLogic.birthdayText(name: "Paul", birthday: DateComponents(month: 5, day: 3), now: now, calendar: cal).contains("in 143 Tagen"))
        XCTAssertEqual(ParityLogic.birthdayText(name: "X", birthday: DateComponents(), now: now, calendar: cal), "Bei X ist kein Geburtstag eingetragen.")
    }

    func testPeriodAndWhenText() {
        XCTAssertEqual(ParityLogic.periodText(start: "2026-12-10", end: "2026-12-10"), "am 10.12.")
        XCTAssertEqual(ParityLogic.periodText(start: "2026-07-01", end: "2026-07-31"), "vom 01.07. bis 31.07.")
        XCTAssertEqual(ParityLogic.periodText(start: "", end: ""), "insgesamt")
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 10))!
        let morning = cal.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 7, minute: 5))!
        XCTAssertEqual(ParityLogic.whenText(morning, now: now, calendar: cal), "morgen um 7:05 Uhr")
        XCTAssertEqual(ParityLogic.whenText(now, now: now, calendar: cal), "heute um 10:00 Uhr")
    }
}
