//
//  WatchPlayerModelTests.swift
//  Mi SpeaksTests
//
//  Watch view-model logic with a mocked synthesizer — no real audio, no
//  audio session, fully deterministic.
//

import AVFoundation
import XCTest
@testable import Mi_Speaks

final class MockSpeakingSynthesizer: SpeakingSynthesizer {
    weak var delegate: AVSpeechSynthesizerDelegate?
    var spokenUtterances: [AVSpeechUtterance] = []
    var pauseCount = 0
    var continueCount = 0
    var stopCount = 0

    /// Dummy used only to satisfy delegate-method signatures.
    let dummy = AVSpeechSynthesizer()

    func speak(_ utterance: AVSpeechUtterance) {
        spokenUtterances.append(utterance)
    }

    @discardableResult
    func pauseSpeaking(at boundary: AVSpeechBoundary) -> Bool {
        pauseCount += 1
        return true
    }

    @discardableResult
    func continueSpeaking() -> Bool {
        continueCount += 1
        return true
    }

    @discardableResult
    func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool {
        stopCount += 1
        return true
    }

    // Helpers to drive the delegate like AVSpeechSynthesizer would.
    func simulateStart() {
        delegate?.speechSynthesizer?(dummy, didStart: spokenUtterances.last!)
    }

    func simulateWord(at range: NSRange) {
        delegate?.speechSynthesizer?(dummy, willSpeakRangeOfSpeechString: range, utterance: spokenUtterances.last!)
    }

    func simulateFinish() {
        delegate?.speechSynthesizer?(dummy, didFinish: spokenUtterances.last!)
    }
}

final class WatchPlayerModelTests: XCTestCase {

    var mock: MockSpeakingSynthesizer!
    var player: WatchPlayerModel!
    let text = "First sentence here. Second one follows! Third ends it."

    override func setUp() {
        super.setUp()
        mock = MockSpeakingSynthesizer()
        player = WatchPlayerModel(synthesizer: mock)
    }

    override func tearDown() {
        mock = nil
        player = nil
        super.tearDown()
    }

    // MARK: - Loading

    func testLoadParsesSentencesAndPositions() {
        let id = UUID()
        player.load(speechID: id, text: text, position: 0)
        XCTAssertEqual(player.sentences.count, 3)
        XCTAssertEqual(player.currentSentenceIndex, 0)
        XCTAssertEqual(player.speechID, id)
        XCTAssertEqual(player.progressPercentage, 0)
    }

    func testLoadResumesAtSavedPosition() {
        // Position inside the second sentence.
        let secondStart = SentenceParser.parse(text)[1].range.location
        player.load(speechID: UUID(), text: text, position: secondStart + 3)
        XCTAssertEqual(player.currentSentenceIndex, 1)
    }

    func testLoadClampsOutOfRangePosition() {
        player.load(speechID: UUID(), text: text, position: 10_000)
        XCTAssertEqual(player.playbackPosition, text.count)
        XCTAssertEqual(player.currentSentenceIndex, 2)
    }

    // MARK: - Transport

    func testPlaySpeaksCurrentSentence() {
        player.load(speechID: UUID(), text: text, position: 0)
        player.play()
        XCTAssertEqual(mock.spokenUtterances.count, 1)
        XCTAssertEqual(mock.spokenUtterances[0].speechString, "First sentence here.")
        mock.simulateStart()
        XCTAssertTrue(player.isSpeaking)
        XCTAssertFalse(player.isPaused)
    }

    func testPauseAndResume() {
        player.load(speechID: UUID(), text: text, position: 0)
        player.play()
        mock.simulateStart()
        player.pause()
        XCTAssertTrue(player.isPaused)
        XCTAssertEqual(mock.pauseCount, 1)
        player.play() // play while paused resumes
        XCTAssertEqual(mock.continueCount, 1)
        XCTAssertFalse(player.isPaused)
    }

    func testStop() {
        player.load(speechID: UUID(), text: text, position: 0)
        player.play()
        mock.simulateStart()
        player.stop()
        XCTAssertEqual(mock.stopCount, 1)
        XCTAssertFalse(player.isSpeaking)
        XCTAssertFalse(player.isPaused)
    }

    // MARK: - Reader animation (word highlight)

    func testWillSpeakRangeHighlightsWordAndTracksPosition() {
        player.load(speechID: UUID(), text: text, position: 0)
        player.play()
        mock.simulateStart()

        // "sentence" is at range 6..<14 within the first sentence.
        mock.simulateWord(at: NSRange(location: 6, length: 8))
        XCTAssertEqual(player.currentWordRange, NSRange(location: 6, length: 8))
        XCTAssertEqual(player.playbackPosition, 6, "absolute position = sentence start + word offset")
    }

    func testWordHighlightOffsetsBySentenceStart() {
        let sentences = SentenceParser.parse(text)
        let secondStart = sentences[1].range.location
        player.load(speechID: UUID(), text: text, position: secondStart)
        player.play()
        mock.simulateStart()

        mock.simulateWord(at: NSRange(location: 7, length: 3))
        XCTAssertEqual(player.playbackPosition, secondStart + 7)
    }

    // MARK: - Sentence chaining

    func testFinishAdvancesToNextSentence() {
        player.load(speechID: UUID(), text: text, position: 0)
        player.play()
        mock.simulateStart()
        mock.simulateFinish()

        XCTAssertEqual(player.currentSentenceIndex, 1)
        XCTAssertEqual(mock.spokenUtterances.count, 2)
        XCTAssertEqual(mock.spokenUtterances[1].speechString, "Second one follows!")
        XCTAssertNil(player.currentWordRange, "highlight clears between sentences")
    }

    func testFinishingLastSentenceCompletesPlayback() {
        player.load(speechID: UUID(), text: text, position: 0)
        player.play()
        for _ in 0..<3 {
            mock.simulateStart()
            mock.simulateFinish()
        }
        XCTAssertEqual(player.playbackPosition, text.count)
        XCTAssertEqual(player.progressPercentage, 100)
        XCTAssertFalse(player.isSpeaking)
        XCTAssertEqual(mock.spokenUtterances.count, 3, "no further utterances after the last sentence")
    }

    func testStopPreventsChaining() {
        player.load(speechID: UUID(), text: text, position: 0)
        player.play()
        mock.simulateStart()
        player.stop()
        mock.simulateFinish() // synthesizer reports the cancelled utterance finishing
        XCTAssertEqual(mock.spokenUtterances.count, 1, "stopped playback must not chain to the next sentence")
    }

    // MARK: - Progress reporting (both-ways sync feed)

    func testProgressReportedOnSentenceBoundariesAndPause() {
        let id = UUID()
        var reports: [(UUID, Int)] = []
        player.load(speechID: id, text: text, position: 0)
        player.onProgress = { reports.append(($0, $1)) }

        player.play()
        mock.simulateStart()
        mock.simulateFinish() // sentence 1 done

        let firstSentence = SentenceParser.parse(text)[0]
        XCTAssertEqual(reports.last?.0, id)
        XCTAssertEqual(reports.last?.1, firstSentence.range.location + firstSentence.range.length)

        mock.simulateWord(at: NSRange(location: 0, length: 6))
        player.pause()
        XCTAssertEqual(reports.last?.1, player.playbackPosition)
    }
}
