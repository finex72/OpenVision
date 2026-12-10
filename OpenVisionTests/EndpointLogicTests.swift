// Nova - EndpointLogicTests.swift
// Pausenlogik: nicht mitten im Satz abschneiden, offene Sätze länger warten, Whisper-Urteil.

import XCTest
@testable import OpenVision

final class EndpointLogicTests: XCTestCase {

    func testOpenSentencesGetMoreTime() {
        for s in ["Ich wollte fragen und", "Das Wetter ist gut, aber", "Kannst du mir sagen weil", "Also ähm",
                  "Ich möchte morgen,", "Ich habe noch…", "Wir fahren mit dem", "i was thinking about the"] {
            XCTAssertTrue(EndpointLogic.looksOpen(s), s)
            XCTAssertEqual(EndpointLogic.requiredSilence(for: s), EndpointLogic.openSilence, s)
        }
    }

    func testClosedSentencesAreFaster() {
        for s in ["Wie wird das Wetter morgen?", "Stell einen Timer auf fünf Minuten.", "Danke!"] {
            XCTAssertFalse(EndpointLogic.looksOpen(s), s)
            XCTAssertEqual(EndpointLogic.requiredSilence(for: s), EndpointLogic.closedSilence, s)
        }
    }

    func testPlainEndingIsBetweenClosedAndOpen() {
        let t = EndpointLogic.requiredSilence(for: "Wie wird das Wetter morgen")
        XCTAssertEqual(t, EndpointLogic.normalSilence)
        XCTAssertGreaterThan(t, EndpointLogic.closedSilence)
        XCTAssertLessThan(t, EndpointLogic.openSilence)
    }

    func testNeverShorterThanOneSecondAfterSpeech() {
        // Mit Stimmerkennung kommt die Hysterese (0,75 s) dazu: insgesamt immer deutlich über 1 s.
        for s in ["", "Hallo", "Wie spät ist es?", "und"] {
            XCTAssertGreaterThanOrEqual(EndpointLogic.delayAfterVADEnd(for: s) + EndpointLogic.vadHysteresis, 1.2, s)
        }
    }

    func testTranscriptOnlyWaitsLonger() {
        let s = "Wie wird das Wetter"
        XCTAssertGreaterThan(EndpointLogic.delayAfterLastPartial(for: s), EndpointLogic.requiredSilence(for: s))
    }

    func testLongTurnsAllowed() {
        XCTAssertGreaterThanOrEqual(EndpointLogic.maxTurnSeconds, 60)
    }

    func testMinimumLength() {
        XCTAssertFalse(EndpointLogic.isLongEnough(speechSeconds: 0.2, transcript: ""))
        XCTAssertTrue(EndpointLogic.isLongEnough(speechSeconds: 0.9, transcript: ""))
        XCTAssertTrue(EndpointLogic.isLongEnough(speechSeconds: 0.2, transcript: "Hallo"))
    }

    func testMergeKeepsEarlierRecognizerRuns() {
        XCTAssertEqual(EndpointLogic.merge(prefix: "", current: "wie wird"), "wie wird")
        XCTAssertEqual(EndpointLogic.merge(prefix: "ich erzähle dir was", current: "und dann ging ich"),
                       "ich erzähle dir was und dann ging ich")
        XCTAssertEqual(EndpointLogic.merge(prefix: "nur vorher", current: " "), "nur vorher")
    }

    func testWhisperVerdict() {
        XCTAssertEqual(EndpointLogic.verdict(text: "Spiel Musik", noSpeech: false, confidence: 0.9, failed: false), .use("Spiel Musik"))
        XCTAssertEqual(EndpointLogic.verdict(text: "Spiel Musik", noSpeech: false, confidence: nil, failed: false), .use("Spiel Musik"))
        XCTAssertEqual(EndpointLogic.verdict(text: "", noSpeech: false, confidence: nil, failed: false), .silent)
        XCTAssertEqual(EndpointLogic.verdict(text: "Danke", noSpeech: true, confidence: nil, failed: false), .silent)
        XCTAssertEqual(EndpointLogic.verdict(text: "ja", noSpeech: false, confidence: 0.05, failed: false), .silent)
        XCTAssertEqual(EndpointLogic.verdict(text: nil, noSpeech: false, confidence: nil, failed: true), .fallback)
    }
}
