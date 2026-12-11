// OpenVision - NovaJobsTests.swift
// Hintergrund-Aufgaben: tolerantes Lesen, Statusübergänge, Ansage-Reihenfolge, Ack, Poll-Takt, Kartentexte.

import XCTest
@testable import OpenVision

final class NovaJobsTests: XCTestCase {

    private func job(_ id: String, _ status: NovaJobStatus, say: String = "", question: String = "",
                     started: Double? = 100, done: Double? = nil, title: String = "Pi-hole") -> NovaJob {
        NovaJob(id: id, title: title, status: status, say: say, question: question, started: started, doneTs: done)
    }

    // MARK: Nicht doppelt ansagen (App-Neustart)

    func testAckedJobIsNeverAnnouncedAgain() {
        var j = job("x", .done, say: "Fertig.", done: 5)
        j.acked = true
        XCTAssertNil(NovaJobAnnouncer.announcement(for: j))
        XCTAssertNil(NovaJobAnnouncer().next(jobs: [j]))
    }

    func testRestoredSpokenKeysStaySpoken() {
        let j = job("y", .done, say: "Fertig.", done: 5)
        var a = NovaJobAnnouncer()
        XCTAssertNotNil(a.next(jobs: [j]))
        a.restore([NovaJobAnnouncer.key(j)])
        XCTAssertNil(a.next(jobs: [j]))
    }

    func testParserReadsAckedFlag() {
        let json = #"{"jobs":[{"id":"a","status":"done","say":"x","acked":true},{"id":"b","status":"done","say":"y"}]}"#
        let jobs = NovaJobParser.parse(try! JSONSerialization.jsonObject(with: Data(json.utf8)))
        XCTAssertEqual(jobs.map(\.acked), [true, false])
    }

    // MARK: Lesen

    func testParseFullAndUnknownFields() {
        let json = #"{"jobs":[{"id":"a","title":"Pi-hole","status":"running","say":"","question":"","started":10.5,"done_ts":null,"extra":1},"# +
            #"{"id":"b","title":"X","status":"done","say":"Fertig.","started":1,"done_ts":2}]}"#
        let jobs = NovaJobParser.parse(try! JSONSerialization.jsonObject(with: Data(json.utf8)))
        XCTAssertEqual(jobs.map(\.id), ["a", "b"])
        XCTAssertEqual(jobs[0].status, .running)
        XCTAssertEqual(jobs[0].started, 10.5)
        XCTAssertNil(jobs[0].doneTs)
        XCTAssertEqual(jobs[1].say, "Fertig.")
        XCTAssertEqual(jobs[1].doneTs, 2)
    }

    func testParseToleratesGarbage() {
        XCTAssertEqual(NovaJobParser.parse([String: Any]()), [])
        XCTAssertEqual(NovaJobParser.parse("nope"), [])
        let jobs = NovaJobParser.parse(["jobs": [["title": "ohne id"], 5, ["id": "z", "status": "fancy_new"], ["id": 7]]])
        XCTAssertEqual(jobs.map(\.id), ["z", "7"])
        XCTAssertEqual(jobs[0].status, .unknown("fancy_new"))
        XCTAssertEqual(jobs[0].title, "Aufgabe")
        XCTAssertFalse(jobs[0].status.isFinished)
        XCTAssertEqual(NovaJobParser.parse([["id": "l", "status": "DONE"]]).first?.status, .done)
    }

    func testClassifyStatusCodes() {
        XCTAssertEqual(NovaJobParser.classify(status: 404, data: Data()), .unsupported)
        XCTAssertEqual(NovaJobParser.classify(status: 500, data: Data()), .failed)
        XCTAssertEqual(NovaJobParser.classify(status: 200, data: Data("kaputt".utf8)), .ok([]))
        XCTAssertEqual(NovaJobParser.classify(status: 200, data: Data(#"{"jobs":[{"id":"a"}]}"#.utf8)).okCount, 1)
    }

    // MARK: Ansage und Ack

    func testOnlyFinishedAndQuestionsAreAnnounced() {
        let a = NovaJobAnnouncer()
        XCTAssertNil(a.next(jobs: [job("r", .running), job("u", .unknown("x"))]))
        let n = a.next(jobs: [job("d", .done, say: "Der Pi-hole läuft.", done: 5)])
        XCTAssertEqual(n?.text, "Der Pi-hole läuft.")
        XCTAssertEqual(n?.needsAck, true)
        XCTAssertEqual(n?.listenAfter, false)
    }

    func testQuestionListensAndDoesNotAck() {
        let a = NovaJobAnnouncer()
        let n = a.next(jobs: [job("q", .needsConfirmation, say: "egal", question: "Soll ich neu starten?")])
        XCTAssertEqual(n?.text, "Soll ich neu starten?")
        XCTAssertEqual(n?.listenAfter, true)
        XCTAssertEqual(n?.needsAck, false)
    }

    func testFallbackTexts() {
        XCTAssertEqual(NovaJobAnnouncer.announcement(for: job("d", .done))?.text, "„Pi-hole“ ist fertig.")
        XCTAssertEqual(NovaJobAnnouncer.announcement(for: job("f", .failed))?.text, "„Pi-hole“ ist fehlgeschlagen.")
        XCTAssertEqual(NovaJobAnnouncer.announcement(for: job("q", .needsInput))?.text, "Ich brauche eine Antwort zu „Pi-hole“.")
    }

    func testOrderIsByFinishTimeAndOneAtATime() {
        var a = NovaJobAnnouncer()
        let jobs = [job("late", .done, say: "B", done: 20), job("early", .failed, say: "A", done: 10)]
        let first = a.next(jobs: jobs)!
        XCTAssertEqual(first.text, "A")
        XCTAssertEqual(a.next(jobs: jobs)?.text, "A")   // ohne didSpeak bleibt es dieselbe Ansage
        a.didSpeak(first)
        XCTAssertEqual(a.next(jobs: jobs)?.text, "B")
        a.didSpeak(a.next(jobs: jobs)!)
        XCTAssertNil(a.next(jobs: jobs))
    }

    func testAckPendingUntilConfirmed() {
        var a = NovaJobAnnouncer()
        let d = a.next(jobs: [job("d", .done, say: "x", done: 1)])!
        a.didSpeak(d)
        XCTAssertEqual(a.pendingAcks, ["d"])
        a.didSpeak(d)
        XCTAssertEqual(a.pendingAcks, ["d"])   // nicht doppelt
        a.didAck("d")
        XCTAssertEqual(a.pendingAcks, [])
    }

    func testQuestionThenDoneAreBothAnnounced() {
        var a = NovaJobAnnouncer()
        let q = a.next(jobs: [job("j", .needsInput, question: "IP?")])!
        a.didSpeak(q)
        XCTAssertEqual(a.pendingAcks, [])
        XCTAssertNil(a.next(jobs: [job("j", .needsInput, question: "IP?")]))   // Frage nur einmal
        XCTAssertEqual(a.next(jobs: [job("j", .done, say: "Erledigt.", done: 9)])?.text, "Erledigt.")
    }

    func testPruneForgetsGoneJobs() {
        var a = NovaJobAnnouncer()
        let d = job("d", .done, say: "x", done: 1)
        a.didSpeak(a.next(jobs: [d])!)
        a.prune(keeping: [d])
        XCTAssertNil(a.next(jobs: [d]))
        a.prune(keeping: [])
        XCTAssertNotNil(a.next(jobs: [d]))   // taucht ein Job mit gleicher id wieder auf, wird er neu angesagt
    }

    func testSpeechOnlyInSilence() {
        XCTAssertTrue(NovaJobSpeech.canSpeak(phase: .standby, speakingJob: false))
        XCTAssertTrue(NovaJobSpeech.canSpeak(phase: .waiting, speakingJob: false))
        for p: NovaPhase in [.listening, .speaking, .thinking, .tool("x"), .starting, .live] {
            XCTAssertFalse(NovaJobSpeech.canSpeak(phase: p, speakingJob: false))
        }
        XCTAssertFalse(NovaJobSpeech.canSpeak(phase: .standby, speakingJob: true))
    }

    // MARK: Poll-Takt

    func testBackoff() {
        XCTAssertEqual(NovaJobPoll.delay(failures: 0, unsupported: false), 5)
        XCTAssertEqual(NovaJobPoll.delay(failures: 1, unsupported: false), 10)
        XCTAssertEqual(NovaJobPoll.delay(failures: 3, unsupported: false), 40)
        XCTAssertEqual(NovaJobPoll.delay(failures: 5, unsupported: false), 120)
        XCTAssertEqual(NovaJobPoll.delay(failures: 99, unsupported: false), 120)
        XCTAssertEqual(NovaJobPoll.delay(failures: 0, unsupported: true), 60)
        XCTAssertNil(NovaJobPoll.problem(failures: 2, unsupported: false))
        XCTAssertNotNil(NovaJobPoll.problem(failures: 3, unsupported: false))
        XCTAssertNil(NovaJobPoll.problem(failures: 9, unsupported: true))
    }

    func testPollOnlyWhenActive() {
        XCTAssertTrue(NovaJobPoll.shouldPoll(appActive: true, sessionActive: false, configured: true))
        XCTAssertTrue(NovaJobPoll.shouldPoll(appActive: false, sessionActive: true, configured: true))
        XCTAssertFalse(NovaJobPoll.shouldPoll(appActive: false, sessionActive: false, configured: true))
        XCTAssertFalse(NovaJobPoll.shouldPoll(appActive: true, sessionActive: true, configured: false))
    }

    // MARK: Karten

    func testElapsedText() {
        let now = Date(timeIntervalSince1970: 1000)
        XCTAssertEqual(NovaJobText.elapsed(since: 990, now: now), "läuft seit Sekunden")
        XCTAssertEqual(NovaJobText.elapsed(since: 1000 - 60, now: now), "läuft seit 1 Min")
        XCTAssertEqual(NovaJobText.elapsed(since: 1000 - 3900, now: now), "läuft seit 1 Std 5 Min")
        XCTAssertEqual(NovaJobText.elapsed(since: nil, now: now), "läuft")
    }

    func testVisibleOrderAndExpiry() {
        let now = Date(timeIntervalSince1970: 10_000)
        let jobs = [job("old", .done, say: "x", done: 10_000 - 700),
                    job("new", .done, say: "y", done: 10_000 - 10),
                    job("run", .running, started: 9_000),
                    job("ask", .needsInput, question: "?", started: 9_500)]
        XCTAssertEqual(NovaJobText.visible(jobs, now: now).map(\.id), ["ask", "run", "new"])
    }

    func testWorkingLineAndCardLine() {
        XCTAssertNil(NovaJobText.working([job("d", .done)]))
        XCTAssertEqual(NovaJobText.working([job("a", .running)]), "Führt aus: Pi-hole")
        XCTAssertEqual(NovaJobText.working([job("a", .running), job("b", .running)]), "Führt aus: Pi-hole (+1)")
        XCTAssertEqual(NovaJobText.line(job("f", .failed), now: Date()), "Fehlgeschlagen")
        XCTAssertEqual(NovaJobText.line(job("q", .needsInput, question: "IP?"), now: Date()), "IP?")
    }
}

private extension NovaJobsResult {
    var okCount: Int? { if case .ok(let l) = self { return l.count } else { return nil } }
}
