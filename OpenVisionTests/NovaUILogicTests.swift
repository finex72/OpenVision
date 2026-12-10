// OpenVision - NovaUILogicTests.swift
// Zustand, Sätze, Fehler in Klartext, Werkzeug-Karten, Feedback, Haptik, Verlauf. Reine Logik, keine Oberfläche.

import XCTest
@testable import OpenVision

final class NovaUILogicTests: XCTestCase {

    // MARK: Phase

    func testPhaseFromAgentState() {
        func p(_ a: VoiceAgentViewModel.AgentState, capturing: Bool = false, listening: Bool = false,
               wake: Bool = true, tool: String? = nil) -> NovaPhase {
            NovaPhaseLogic.phase(agent: a, capturing: capturing, listening: listening, wakeWordEnabled: wake, tool: tool)
        }
        XCTAssertEqual(p(.idle), .standby)
        XCTAssertEqual(p(.idle, listening: true), .waiting)
        XCTAssertEqual(p(.idle, listening: true, wake: false), .standby)
        XCTAssertEqual(p(.idle, capturing: true), .listening)
        XCTAssertEqual(p(.thinking), .thinking)
        XCTAssertEqual(p(.thinking, tool: "set_timer"), .tool("set_timer"))
        XCTAssertEqual(p(.speaking), .speaking)
        XCTAssertEqual(NovaPhaseLogic.label(.tool("set_timer")), "Führt aus: Timer")
        XCTAssertEqual(NovaPhaseLogic.label(.listening), "Hört zu")
    }

    // MARK: Sätze

    func testSentencesSplitAndKeepTail() {
        XCTAssertEqual(NovaSentences.split("Das ist gut. Wirklich? Ja! Und noch"),
                       ["Das ist gut.", "Wirklich?", "Ja!", "Und noch"])
        XCTAssertEqual(NovaSentences.split(""), [])
    }

    func testSentencesIgnoreDecimalsAndAbbreviations() {
        XCTAssertEqual(NovaSentences.split("Es sind 3.5 Grad. Nimm z. B. eine Jacke."),
                       ["Es sind 3.5 Grad.", "Nimm z. B. eine Jacke."])
    }

    // MARK: Fehler

    func testProblemsAreGermanAndActionable() {
        XCTAssertFalse(NovaProblems.from("Speech recognition not authorized").retry)
        XCTAssertEqual(NovaProblems.from("The request timed out.").title, "Das Brain antwortet nicht")
        XCTAssertEqual(NovaProblems.from("Failed to connect: Could not connect to the server.").title,
                       "Das Brain ist nicht erreichbar")
        XCTAssertEqual(NovaProblems.from("Etwas ganz anderes").title, "Etwas ganz anderes")
    }

    // MARK: Karten

    func testTimerCard() {
        let now = Date(timeIntervalSince1970: 1000)
        let c = NovaToolCards.make(name: "set_timer", args: ["seconds": 300, "label": "pasta"],
                                   result: "Timer set: pasta for 5 min.", now: now)
        XCTAssertEqual(c.kind, .timer)
        XCTAssertEqual(c.title, "Pasta")
        XCTAssertEqual(c.totalSeconds, 300)
        XCTAssertEqual(c.endsAt, now.addingTimeInterval(300))
        XCTAssertEqual(NovaToolCards.make(name: "set_timer", args: ["seconds": 0], result: "A timer needs a duration", now: now).kind, .failed)
        XCTAssertEqual(NovaToolCards.make(name: "play_music", args: [:], result: nil, now: now).kind, .failed)
        XCTAssertEqual(NovaToolCards.make(name: "identify_song", args: [:], result: "Titel von Künstler", now: now).kind, .song)
    }

    func testDurationText() {
        XCTAssertEqual(NovaDuration.text(90), "1 Min 30 Sek")
        XCTAssertEqual(NovaDuration.text(3600), "1 Std")
        XCTAssertEqual(NovaDuration.clock(272), "04:32")
        XCTAssertEqual(NovaDuration.clock(3725), "1:02:05")
        let end = Date(timeIntervalSince1970: 100)
        XCTAssertEqual(NovaDuration.remainingFraction(endsAt: end, total: 100, now: Date(timeIntervalSince1970: 50)), 0.5, accuracy: 0.001)
        XCTAssertEqual(NovaDuration.remainingFraction(endsAt: end, total: 100, now: Date(timeIntervalSince1970: 200)), 0)
    }

    // MARK: Feedback, Haptik, Beispiele

    func testFeedbackBody() {
        let long = String(repeating: "a", count: 900)
        let b = NovaFeedback.body(kind: .tooLong, question: "Wie spät?", answer: long, mode: "Assistent",
                                  now: Date(timeIntervalSince1970: 5))
        XCTAssertEqual(b["rating"] as? String, "zu_lang")
        XCTAssertEqual((b["answer"] as? String)?.count, 600)
        XCTAssertEqual(b["ts"] as? Double, 5)
    }

    func testHapticEvents() {
        XCTAssertEqual(NovaHapticLogic.event(from: .waiting, to: .listening), .listeningStart)
        XCTAssertEqual(NovaHapticLogic.event(from: .speaking, to: .listening), .replyEnd)
        XCTAssertNil(NovaHapticLogic.event(from: .listening, to: .thinking))
        XCTAssertNil(NovaHapticLogic.event(from: .thinking, to: .speaking))
    }

    func testSixExamples() {
        XCTAssertEqual(NovaExamples.all.count, 6)
        XCTAssertEqual(Set(NovaExamples.all.map(\.phrase)).count, 6)
    }

    // MARK: Zuletzt

    func testRecentTakesNewestThreeWithAnswers() {
        let t0 = Date(timeIntervalSince1970: 1000)
        var c = Conversation()
        for i in 0..<5 {
            c.addMessage(Message(role: .user, content: "Frage \(i)", timestamp: t0.addingTimeInterval(Double(i) * 10)))
            c.addMessage(Message(role: .assistant, content: "Antwort \(i)", timestamp: t0.addingTimeInterval(Double(i) * 10 + 1)))
        }
        let items = NovaRecent.latest([c], limit: 3)
        XCTAssertEqual(items.map(\.question), ["Frage 4", "Frage 3", "Frage 2"])
        XCTAssertEqual(items.first?.answer, "Antwort 4")
    }
}
