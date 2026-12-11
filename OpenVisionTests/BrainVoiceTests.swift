// Nova - BrainVoiceTests.swift
// Musik-Logik, Brain-Antworten (Whisper) und Audioformat-Erkennung. Reine Logik, kein Netz.

import XCTest
@testable import OpenVision

final class BrainVoiceTests: XCTestCase {

    // MARK: Musik

    func testParseTrack() {
        let t = MusicLogic.parseTrack(["title": "Wonderful Dream", "artist": "Melanie Thornton", "url": "https://x/a.mp3"])
        XCTAssertEqual(t, MusicLogic.Track(title: "Wonderful Dream", artist: "Melanie Thornton", url: "https://x/a.mp3"))
        XCTAssertNil(MusicLogic.parseTrack(["title": "x", "url": ""]))
        XCTAssertNil(MusicLogic.parseTrack(["title": "x"]))
        XCTAssertNil(MusicLogic.parseTrack("kaputt"))
        XCTAssertEqual(MusicLogic.parseTrack(["url": "/a"])?.title, "")
    }

    func testStreamUrlFromBrainTool() {
        let t = MusicLogic.parseTrack(["stream_url": "/nova/api/music/stream/abc", "title": "Lied", "artist": "Band"])
        XCTAssertEqual(t, MusicLogic.Track(title: "Lied", artist: "Band", url: "/nova/api/music/stream/abc"))
        // stream_url gewinnt, wenn beides da ist
        XCTAssertEqual(MusicLogic.parseTrack(["stream_url": "/a", "url": "/b"])?.url, "/a")
        XCTAssertNil(MusicLogic.parseTrack(["stream_url": "  "]))
        XCTAssertEqual(MusicLogic.action(from: nil, hasQuery: true), .play)
        XCTAssertEqual(MusicLogic.duckFactor, 0.25)
    }

    func testSpokenSentencesAreShortGerman() {
        let t = MusicLogic.Track(title: "Wonderful Dream", artist: "Melanie Thornton", url: "u")
        XCTAssertEqual(MusicLogic.nowPlaying(t), "Läuft: Wonderful Dream von Melanie Thornton.")
        XCTAssertEqual(MusicLogic.nowPlaying(.init(title: "Lied", artist: "", url: "u")), "Läuft: Lied.")
        XCTAssertEqual(MusicLogic.notFound, "Konnte nichts finden.")
    }

    func testActions() {
        XCTAssertEqual(MusicLogic.action(from: nil, hasQuery: true), .play)
        XCTAssertEqual(MusicLogic.action(from: "play", hasQuery: false), .resume)
        XCTAssertEqual(MusicLogic.action(from: "Pause", hasQuery: false), .pause)
        XCTAssertEqual(MusicLogic.action(from: "weiter", hasQuery: false), .resume)
        XCTAssertEqual(MusicLogic.action(from: "Stopp", hasQuery: false), .stop)
        XCTAssertEqual(MusicLogic.action(from: "lauter", hasQuery: false), .louder)
        XCTAssertEqual(MusicLogic.action(from: "leiser", hasQuery: false), .quieter)
        XCTAssertEqual(MusicLogic.action(from: "quatsch", hasQuery: true), .play)
    }

    func testVolumeSteps() {
        XCTAssertEqual(MusicLogic.volume(0.5, louder: true), 0.75)
        XCTAssertEqual(MusicLogic.volume(0.5, louder: false), 0.25)
        XCTAssertNil(MusicLogic.volume(1, louder: true))
        XCTAssertNil(MusicLogic.volume(0, louder: false))
    }

    // MARK: Whisper-Antwort

    func testTranscribeParsingOptionalFields() {
        let full = NovaAPI.parseTranscribe(["text": " Spiel Musik ", "confidence": 0.91, "no_speech": false, "duration_s": 2.4])
        XCTAssertEqual(full, NovaAPI.TranscribeResult(text: "Spiel Musik", noSpeech: false, confidence: 0.91, durationSeconds: 2.4))
        let bare = NovaAPI.parseTranscribe(["text": "Hallo"])
        XCTAssertEqual(bare.text, "Hallo"); XCTAssertFalse(bare.noSpeech); XCTAssertNil(bare.confidence)
        XCTAssertTrue(NovaAPI.parseTranscribe(["no_speech": true]).noSpeech)
        XCTAssertEqual(NovaAPI.parseTranscribe([:]).text, "")
    }

    // MARK: Audioformat

    func testAudioExtensionBySniffing() {
        XCTAssertEqual(CloudTTSService.audioExtension(for: Data("RIFF....WAVE".utf8)), "wav")
        XCTAssertEqual(CloudTTSService.audioExtension(for: Data([0, 0, 0, 0x20] + Array("ftypM4A ".utf8))), "m4a")
        XCTAssertEqual(CloudTTSService.audioExtension(for: Data("ID3\u{3}".utf8)), "mp3")
        XCTAssertEqual(CloudTTSService.audioExtension(for: Data([0xFF, 0xFB, 0x90, 0x00])), "mp3")
        XCTAssertEqual(CloudTTSService.audioExtension(for: Data()), "wav")
    }
}
