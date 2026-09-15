//
//  VoicePreviewerTests.swift
//  Mi SpeaksTests
//
//  Preview behavior with a mocked synthesizer — no real audio.
//

import AVFoundation
import XCTest
@testable import Mi_Speaks

@MainActor
final class VoicePreviewerTests: XCTestCase {

    var mock: MockSpeakingSynthesizer!
    var previewer: VoicePreviewer!

    override func setUp() async throws {
        try await super.setUp()
        mock = MockSpeakingSynthesizer()
        previewer = VoicePreviewer(synthesizer: mock)
    }

    override func tearDown() async throws {
        previewer = nil
        mock = nil
        try await super.tearDown()
    }

    func testSampleTextNamesTheVoice() {
        XCTAssertEqual(VoicePreviewer.sampleText(forVoiceNamed: "Samantha"), "Hi, I'm Samantha.")
    }

    func testPreviewSpeaksSampleInRequestedVoice() {
        let voice = AVSpeechSynthesisVoice.speechVoices().first
        previewer.preview(name: "Samantha", voice: voice)

        XCTAssertEqual(mock.spokenUtterances.count, 1)
        XCTAssertEqual(mock.spokenUtterances[0].speechString, "Hi, I'm Samantha.")
        XCTAssertEqual(mock.spokenUtterances[0].voice, voice)
    }

    func testNewPreviewStopsThePreviousOne() {
        previewer.preview(name: "Samantha", voice: nil)
        XCTAssertEqual(mock.stopCount, 0, "first preview has nothing to stop")

        previewer.preview(name: "Daniel", voice: nil)
        XCTAssertEqual(mock.stopCount, 1, "starting a preview stops the running one")
        XCTAssertEqual(mock.spokenUtterances.count, 2)
        XCTAssertEqual(mock.spokenUtterances[1].speechString, "Hi, I'm Daniel.")
    }

    func testStopOnlyActsWhilePreviewing() {
        previewer.stop()
        XCTAssertEqual(mock.stopCount, 0)

        previewer.preview(name: "Samantha", voice: nil)
        previewer.stop()
        XCTAssertEqual(mock.stopCount, 1)

        previewer.stop()
        XCTAssertEqual(mock.stopCount, 1, "second stop is a no-op")
    }
}
