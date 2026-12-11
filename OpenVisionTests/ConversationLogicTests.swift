// Nova - ConversationLogicTests.swift
// Folgefenster, Echo beim Dazwischenreden, Sprechtempo, Pausen im Folgefenster. Reine Logik, kein Mikrofon.

import AVFoundation
import XCTest
@testable import OpenVision

final class ConversationLogicTests: XCTestCase {

    // MARK: Folgefenster

    func testWindowDefaultsAndQuestions() {
        XCTAssertEqual(FollowUpLogic.window(reply: "Es ist 14 Uhr.", base: 5, enabled: true), 5)
        XCTAssertEqual(FollowUpLogic.window(reply: "Soll ich den Timer starten?", base: 5, enabled: true), 8)
        XCTAssertEqual(FollowUpLogic.window(reply: "Soll ich das tun? ", base: 12, enabled: true), 12)
        XCTAssertEqual(FollowUpLogic.window(reply: "Klar.", base: 5, enabled: false), 0)
    }

    func testWindowIsClamped() {
        XCTAssertEqual(FollowUpLogic.window(reply: "Ok.", base: 0, enabled: true), 3)
        XCTAssertEqual(FollowUpLogic.window(reply: "Ok.", base: 99, enabled: true), 15)
    }

    func testQuestionDetection() {
        XCTAssertTrue(FollowUpLogic.isQuestion("Das Wetter ist gut. Möchtest du Details?"))
        XCTAssertTrue(FollowUpLogic.isQuestion("Meinst du „Berlin“?\n"))
        XCTAssertFalse(FollowUpLogic.isQuestion("Du hast gefragt, ob es regnet. Nein."))
        XCTAssertFalse(FollowUpLogic.isQuestion(""))
    }

    func testRemainingNeverNegative() {
        let end = Date(timeIntervalSince1970: 100)
        XCTAssertEqual(FollowUpLogic.remaining(endsAt: end, now: Date(timeIntervalSince1970: 97)), 3)
        XCTAssertEqual(FollowUpLogic.remaining(endsAt: end, now: Date(timeIntervalSince1970: 120)), 0)
    }

    // MARK: Endpunkt im Folgefenster

    func testFollowUpIsMoreGenerousButSameOrder() {
        for s in ["Wie spät ist es?", "Wie spät ist es", "Ich wollte fragen und"] {
            XCTAssertEqual(EndpointLogic.requiredSilence(for: s, followUp: true) - EndpointLogic.requiredSilence(for: s),
                           EndpointLogic.followUpExtra, accuracy: 0.0001, s)
        }
        XCTAssertEqual(EndpointLogic.requiredSilence(for: "Hallo?", followUp: true), 1.6, accuracy: 0.0001)
        XCTAssertEqual(EndpointLogic.requiredSilence(for: "und", followUp: true), 2.7, accuracy: 0.0001)
    }

    // MARK: Echo / Dazwischenreden

    private let spoken = "Morgen wird es in Hamburg sonnig, mit bis zu 18 Grad. Am Abend zieht Regen auf."

    func testOwnVoiceEchoIsNoBargeIn() {
        XCTAssertFalse(EchoLogic.isBargeIn(heard: "morgen wird es in Hamburg sonnig", spoken: spoken))
        XCTAssertFalse(EchoLogic.isBargeIn(heard: "Morgen wird es in Hamburg sonnig mit bis zu 18 Grad Am Abend", spoken: spoken))
        // Ein, zwei verhörte Wörter im Echo reichen nicht.
        XCTAssertFalse(EchoLogic.isBargeIn(heard: "morgen wird es in Hamburg Sonne mit bis zu achtzehn Grad", spoken: spoken))
        XCTAssertFalse(EchoLogic.isBargeIn(heard: "", spoken: spoken))
    }

    func testUserInterjectionIsBargeIn() {
        XCTAssertTrue(EchoLogic.isBargeIn(heard: "Nein warte mal kurz", spoken: spoken))
        XCTAssertTrue(EchoLogic.isBargeIn(heard: "morgen wird es Nein warte mal kurz", spoken: spoken))
        XCTAssertFalse(EchoLogic.isBargeIn(heard: "Moment", spoken: spoken))   // ein Wort: nur "Stopp"-Wege
    }

    func testUserPartDropsEchoWords() {
        XCTAssertEqual(EchoLogic.userPart(heard: "morgen wird es Nein warte mal kurz", spoken: spoken), "Nein warte mal kurz")
        XCTAssertEqual(EchoLogic.userPart(heard: "Hamburg", spoken: spoken), "")
        XCTAssertEqual(EchoLogic.userPart(heard: "Wie wird das Wetter?", spoken: ""), "Wie wird das Wetter?")
    }

    func testFoldingIgnoresAccentsCaseAndPunctuation() {
        XCTAssertTrue(EchoLogic.isEcho("Grad,", spoken: EchoLogic.tokens("bis zu 18 Grad.")))
        XCTAssertTrue(EchoLogic.isEcho("Café", spoken: EchoLogic.tokens("im cafe")))
        XCTAssertTrue(EchoLogic.isEcho("Wetters", spoken: EchoLogic.tokens("das Wetter")))   // Endung verhört
        XCTAssertFalse(EchoLogic.isEcho("Sonne", spoken: EchoLogic.tokens("sonnig")))        // anderes Wort
    }

    // MARK: Sprechtempo

    func testSpeechTempo() {
        XCTAssertEqual(SpeechTempo.rate(factor: nil), AVSpeechUtteranceDefaultSpeechRate)
        XCTAssertGreaterThan(SpeechTempo.rate(factor: 1.15), AVSpeechUtteranceDefaultSpeechRate)
        XCTAssertLessThan(SpeechTempo.rate(factor: 0.85), AVSpeechUtteranceDefaultSpeechRate)
        XCTAssertEqual(SpeechTempo.rate(factor: 50), SpeechTempo.rate(factor: 1.3))
        XCTAssertLessThanOrEqual(SpeechTempo.rate(factor: 50), AVSpeechUtteranceMaximumSpeechRate)
    }
}
