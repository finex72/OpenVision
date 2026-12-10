// OpenVision - WakeWordLogicTests.swift
// "Hey Nova, wie ist das Wetter?" in one sentence, local stop words, streamed replies (SSE),
// recognizer hints and the WAV for Brain-Whisper. Pure logic, no microphone or network.

import XCTest
@testable import OpenVision

final class WakeWordLogicTests: XCTestCase {

    // MARK: - Wake word + question in one sentence

    func testQuestionAfterWakeWordIsKept() {
        let m = WakeWordLogic.match("Hey Nova, wie ist das Wetter?")
        XCTAssertEqual(m?.rest, "wie ist das Wetter?")
        XCTAssertEqual(m?.tokenStart, 0)
        XCTAssertEqual(WakeWordLogic.match("Hallo Nova wie spät ist es")?.rest, "wie spät ist es")
        XCTAssertEqual(WakeWordLogic.match("Ok Nova: Timer auf fünf Minuten")?.rest, "Timer auf fünf Minuten")
    }

    func testBareNameWakesWithEmptyRest() {
        XCTAssertEqual(WakeWordLogic.match("Nova")?.rest, "")
        XCTAssertEqual(WakeWordLogic.match("Hey Nova")?.rest, "")
        XCTAssertEqual(WakeWordLogic.match("Nova, was kostet das?")?.rest, "was kostet das?")
    }

    func testMishearingsAreTolerated() {
        XCTAssertEqual(WakeWordLogic.match("Hey Noba wie ist das Wetter")?.rest, "wie ist das Wetter")
        XCTAssertEqual(WakeWordLogic.match("hey nowa")?.rest, "")
        XCTAssertEqual(WakeWordLogic.match("Hallo Nofa, spiel Musik")?.rest, "spiel Musik")
        XCTAssertEqual(WakeWordLogic.match("hey no va was kostet das")?.rest, "was kostet das")
        XCTAssertEqual(WakeWordLogic.match("heynova wie geht's")?.rest, "wie geht's")
    }

    func testNoFalseWakeUps() {
        XCTAssertNil(WakeWordLogic.match("Wie ist das Wetter heute"))
        XCTAssertNil(WakeWordLogic.match("Ich war letztes Jahr in Nova Scotia"))
        XCTAssertNil(WakeWordLogic.match("Das ist eine Supernova"))
        XCTAssertNil(WakeWordLogic.match("Nora kommt gleich"))
        XCTAssertNil(WakeWordLogic.match(""))
    }

    func testOldWakePhraseStillWorksWhenPassedIn() {
        let m = WakeWordLogic.match("Ok Vision wie spät ist es", extraPhrases: ["Ok Vision"])
        XCTAssertEqual(m?.rest, "wie spät ist es")
        XCTAssertNil(WakeWordLogic.match("Ok Vision wie spät ist es"))
    }

    func testStrippingOnlyAtTheStart() {
        XCTAssertEqual(WakeWordLogic.strippingWakeWord("Hey Nova, wie ist das Wetter?"), "wie ist das Wetter?")
        XCTAssertEqual(WakeWordLogic.strippingWakeWord("ähm hey nova wie spät"), "wie spät")
        XCTAssertEqual(WakeWordLogic.strippingWakeWord("Wie ist Nova gestern gelaufen?"), "Wie ist Nova gestern gelaufen?")
        XCTAssertEqual(WakeWordLogic.strippingWakeWord("  Was gibt es Neues  "), "Was gibt es Neues")
    }

    // MARK: - Stop

    func testStopWords() {
        for text in ["Stopp", "Stopp!", "Halt", "Ruhe", "Stop", "Sei still", "Das reicht", "Stopp, danke"] {
            XCTAssertTrue(WakeWordLogic.isStopCommand(text), text)
        }
    }

    func testStopWithWakeWord() {
        XCTAssertTrue(WakeWordLogic.isStopCommand("Nova stopp"))
        XCTAssertTrue(WakeWordLogic.isStopCommand("Hey Nova, stopp"))
        XCTAssertTrue(WakeWordLogic.isStopCommand("Hey Nova sei still"))
    }

    func testNormalSentencesAreNotStops() {
        for text in ["Wie ist das Wetter", "Hey Nova wie ist das Wetter", "Das ist halt so",
                     "Such Ruhe Musik", "Nova such Ruhe Musik", "Stop video", "Stoppe das Video nicht"] {
            XCTAssertFalse(WakeWordLogic.isStopCommand(text), text)
        }
    }

    func testStopAtTheEndOfAnEchoedReply() {
        let heard = "Das Wetter ist heute schön und warm stopp"
        XCTAssertTrue(WakeWordLogic.isStopCommand(heard, tailMode: true))
        XCTAssertFalse(WakeWordLogic.isStopCommand(heard, tailMode: false))
    }

    // MARK: - Recognizer hints

    func testContextualStrings() {
        let list = WakeWordLogic.contextualStrings(wakeWord: "Hey Nova", memoryWords: ["Anna", "Berlin"])
        XCTAssertTrue(list.contains("Nova"))
        XCTAssertTrue(list.contains("Anna"))
        XCTAssertEqual(list.filter { $0.lowercased() == "hey nova" }.count, 1)
    }

    func testContextWordsFromFacts() {
        let words = WakeWordLogic.contextWords(fromFacts: ["Freundin heißt Anna", "Wohnt in Berlin"])
        XCTAssertTrue(words.contains("Anna"))
        XCTAssertTrue(words.contains("Berlin"))
        XCTAssertFalse(words.contains("Freundin"))   // first word of a sentence is skipped
    }

    func testWhisperLanguage() {
        XCTAssertEqual(WakeWordLogic.whisperLanguage("de-DE"), "de")
        XCTAssertEqual(WakeWordLogic.whisperLanguage("en-US"), "en")
        XCTAssertEqual(WakeWordLogic.whisperLanguage("hi-IN"), "hi")
        XCTAssertEqual(WakeWordLogic.whisperLanguage("fr-FR"), "")
    }

    func testWavHeader() {
        let wav = [UInt8](UtteranceRecorder.wav(from: [0, 1, -1]))
        XCTAssertEqual(wav.count, 44 + 6)
        XCTAssertEqual(String(bytes: wav[0..<4], encoding: .ascii), "RIFF")
        XCTAssertEqual(String(bytes: wav[8..<12], encoding: .ascii), "WAVE")
        XCTAssertEqual(Int(wav[24]) + Int(wav[25]) * 256, 16_000)   // sample rate
        XCTAssertEqual(Int(wav[40]), 6)                              // data size
        XCTAssertEqual(wav[48], 0xFF)                                // -1 as little-endian Int16
        XCTAssertEqual(wav[49], 0xFF)
    }

    // MARK: - Streamed reply (SSE)

    func testSentencesAccumulate() {
        var acc = ChatStreamAccumulator()
        XCTAssertTrue(acc.ingest(line: #"data: {"choices":[{"delta":{"content":" Es ist sonnig. "}}]}"#))
        XCTAssertTrue(acc.ingest(line: #"data: {"choices":[{"delta":{"content":"Morgen Regen."}}]}"#))
        XCTAssertEqual(acc.content, "Es ist sonnig. Morgen Regen.")
        XCTAssertFalse(acc.finished)
        XCTAssertFalse(acc.ingest(line: "data: [DONE]"))
        XCTAssertTrue(acc.finished)
        XCTAssertTrue(acc.toolCalls.isEmpty)
    }

    func testOtherLinesAreIgnored() {
        var acc = ChatStreamAccumulator()
        XCTAssertFalse(acc.ingest(line: ": keep-alive"))
        XCTAssertFalse(acc.ingest(line: ""))
        XCTAssertFalse(acc.ingest(line: "data: not json"))
        XCTAssertEqual(acc.content, "")
    }

    func testToolCallsArriveInPieces() {
        var acc = ChatStreamAccumulator()
        acc.ingest(line: #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","function":{"name":"set_timer","arguments":"{\"minutes\":"}}]}}]}"#)
        acc.ingest(line: #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"5}"}}]},"finish_reason":"tool_calls"}]}"#)
        XCTAssertEqual(acc.toolCalls.count, 1)
        XCTAssertEqual(acc.toolCalls[0].id, "c1")
        XCTAssertEqual(acc.toolCalls[0].name, "set_timer")
        XCTAssertEqual(acc.toolCalls[0].arguments, #"{"minutes":5}"#)
        XCTAssertEqual((acc.assistantMessage["tool_calls"] as? [[String: Any]])?.count, 1)
    }

    func testWholeMessageInTheLastChunk() {
        var acc = ChatStreamAccumulator()
        acc.apply(["content": "Ich stelle den Timer.", "tool_calls": [["function": ["name": "set_timer", "arguments": "{}"]]]])
        XCTAssertEqual(acc.content, "Ich stelle den Timer.")
        XCTAssertEqual(acc.toolCalls.first?.id, "call_0")   // missing id gets one
    }

    func testStreamError() {
        var acc = ChatStreamAccumulator()
        acc.ingest(line: #"data: {"error":{"message":"boom"}}"#)
        XCTAssertEqual(acc.errorText, "boom")
        XCTAssertEqual(acc.content, "")
    }
}
