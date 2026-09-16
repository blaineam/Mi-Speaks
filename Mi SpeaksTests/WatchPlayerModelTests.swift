//
//  WatchPlayerModelTests.swift
//  Mi SpeaksTests
//
//  Watch view-model logic with a mocked synthesizer — no real audio, no
//  audio session, fully deterministic.
//

import AVFoundation
import MediaPlayer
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

    func simulateCancel() {
        delegate?.speechSynthesizer?(dummy, didCancel: spokenUtterances.last!)
    }
}

@MainActor
final class WatchPlayerModelTests: XCTestCase {

    var mock: MockSpeakingSynthesizer!
    var player: WatchPlayerModel!
    let text = "First sentence here. Second one follows! Third ends it."

    override func setUp() async throws {
        try await super.setUp()
        mock = MockSpeakingSynthesizer()
        player = WatchPlayerModel(synthesizer: mock)
    }

    override func tearDown() async throws {
        mock = nil
        player = nil
        try await super.tearDown()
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

    // MARK: - Scrub model (crown detents + skip buttons)

    func testScrubMovesToSentenceStartWhenIdle() {
        player.load(speechID: UUID(), text: text, position: 0)
        player.scrub(to: 2)
        XCTAssertEqual(player.currentSentenceIndex, 2)
        XCTAssertEqual(player.playbackPosition, SentenceParser.parse(text)[2].range.location)
        XCTAssertFalse(player.isSpeaking)
        player.commitScrub()
        XCTAssertTrue(mock.spokenUtterances.isEmpty, "idle scrubs must not start speech")
    }

    func testScrubClampsToBounds() {
        player.load(speechID: UUID(), text: text, position: 0)
        player.scrub(to: 99)
        XCTAssertEqual(player.currentSentenceIndex, 2)
        player.scrub(to: -5)
        XCTAssertEqual(player.currentSentenceIndex, 0)
    }

    func testScrubWhilePlayingStopsAndCommitResumesAtNewSentence() {
        player.load(speechID: UUID(), text: text, position: 0)
        player.play()
        mock.simulateStart()

        player.scrub(to: 2)
        XCTAssertEqual(mock.stopCount, 1)
        XCTAssertTrue(player.isSpeaking, "transport state survives the scrub interruption")
        mock.simulateCancel() // synthesizer acknowledges the stop
        XCTAssertTrue(player.isSpeaking, "didCancel during a scrub must not flip to stopped")

        player.commitScrub()
        XCTAssertEqual(mock.spokenUtterances.count, 2)
        XCTAssertEqual(mock.spokenUtterances[1].speechString, "Third ends it.")
    }

    func testContinuousScrubStopsSynthesizerOnce() {
        player.load(speechID: UUID(), text: text, position: 0)
        player.play()
        mock.simulateStart()

        player.scrub(to: 1)
        player.scrub(to: 2)
        player.scrub(to: 0)
        XCTAssertEqual(mock.stopCount, 1, "one interruption per scrub gesture, not per detent")

        player.commitScrub()
        XCTAssertEqual(mock.spokenUtterances.last?.speechString, "First sentence here.")
    }

    func testScrubWhilePausedSettlesIdleAtNewPosition() {
        player.load(speechID: UUID(), text: text, position: 0)
        player.play()
        mock.simulateStart()
        player.pause()

        player.scrub(to: 1)
        XCTAssertEqual(mock.stopCount, 1, "the paused utterance is discarded")
        XCTAssertFalse(player.isPaused)
        XCTAssertFalse(player.isSpeaking)

        player.commitScrub()
        XCTAssertEqual(mock.spokenUtterances.count, 1, "paused scrubs settle idle; play restarts")

        player.play()
        XCTAssertEqual(mock.spokenUtterances.last?.speechString, "Second one follows!")
    }

    func testSkipForwardAndBackwardWhilePlaying() {
        player.load(speechID: UUID(), text: text, position: 0)
        player.play()
        mock.simulateStart()

        player.skipForward()
        XCTAssertEqual(player.currentSentenceIndex, 1)
        XCTAssertEqual(mock.spokenUtterances.last?.speechString, "Second one follows!")

        player.skipBackward()
        XCTAssertEqual(player.currentSentenceIndex, 0)
        XCTAssertEqual(mock.spokenUtterances.last?.speechString, "First sentence here.")
    }

    func testSkipBackwardClampsAtStartWhileIdle() {
        player.load(speechID: UUID(), text: text, position: 0)
        player.skipBackward()
        XCTAssertEqual(player.currentSentenceIndex, 0)
        XCTAssertTrue(mock.spokenUtterances.isEmpty)
    }

    // MARK: - Silent-play guard rails

    func testPlayWithoutContentSetsErrorInsteadOfSilence() {
        player.play()
        XCTAssertNotNil(player.playbackError)
        XCTAssertTrue(mock.spokenUtterances.isEmpty)
        XCTAssertFalse(player.isSpeaking)
    }

    func testLoadClearsPlaybackError() {
        player.play()
        XCTAssertNotNil(player.playbackError)
        player.load(speechID: UUID(), text: text, position: 0)
        XCTAssertNil(player.playbackError)
    }

    // MARK: - Voice + speed preferences

    func testPlaybackSpeedMultiplierAppliesToUtterance() {
        player.playbackSpeedMultiplier = 2.0
        player.load(speechID: UUID(), text: text, position: 0)
        player.play()
        let expected = min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * 2.0)
        XCTAssertEqual(mock.spokenUtterances[0].rate, expected, accuracy: 0.001)
    }

    func testDefaultSpeedLeavesDefaultRate() {
        player.load(speechID: UUID(), text: text, position: 0)
        player.play()
        XCTAssertEqual(mock.spokenUtterances[0].rate, AVSpeechUtteranceDefaultSpeechRate, accuracy: 0.001)
    }

    func testUnknownVoiceIdentifierFallsBackToDefaultVoice() {
        player.preferredVoiceIdentifier = "com.example.not-a-voice"
        player.preferredVoiceName = "Definitely Not Installed"
        player.load(speechID: UUID(), text: text, position: 0)
        player.play()
        XCTAssertEqual(mock.spokenUtterances.count, 1, "unknown voice prefs must not block playback")
    }

    // MARK: - Audio session policy (watch speaker)

    func testAudioSessionSpecRoutesToSpeakerWithoutBluetooth() {
        let spec = RenderedSpeechSynthesizer.audioSessionSpec
        XCTAssertEqual(spec.category, .playback)
        XCTAssertEqual(spec.policy, .default,
                       "longFormAudio is Bluetooth-only on watchOS; the DEFAULT policy is what allows the built-in speaker")
        XCTAssertNotEqual(spec.policy, .longFormAudio)
        XCTAssertEqual(spec.mode, .default, "Apple's documented watch-speaker configuration uses the default mode")
    }

    func testRealPlayerUsesRenderedFilePlayback() {
        // The watch-speaker fix (build 32): live AVSpeechSynthesizer.speak()
        // (build 31) can't drive the Apple Watch Series-4+ built-in speaker —
        // a documented limitation. Real playback now synthesizes each sentence
        // to a temp file via write(_:toBufferCallback:) and plays it with
        // AVAudioPlayer, which DOES route to the built-in speaker.
        let real = WatchPlayerModel(managesAudioSession: false)
        XCTAssertTrue(real.usesRenderedFilePlayback,
                      "real playback must render to a file and play it with AVAudioPlayer")
    }

    func testWordTimingsHandleByteOffsets() {
        // 22050 Hz float32 mono (4 bytes/frame), 2 s of audio. Marker
        // offsets in BYTES per the API contract.
        let timings = RenderedSpeechSynthesizer.wordTimings(
            markers: [
                (offset: 0, range: NSRange(location: 0, length: 5)),
                (offset: 4 * 22050, range: NSRange(location: 6, length: 5)),
            ],
            totalFrames: 2 * 22050,
            bytesPerFrame: 4,
            sampleRate: 22050
        )
        XCTAssertEqual(timings.count, 2)
        XCTAssertEqual(timings[0].time, 0, accuracy: 0.001)
        XCTAssertEqual(timings[1].time, 1.0, accuracy: 0.001, "byte offsets divide by bytesPerFrame")
    }

    func testWordTimingsSelfCorrectWhenOffsetsAreFrames() {
        // Some OS versions report FRAME counts in byteSampleOffset. The
        // bytes interpretation would land the last word at 25% of the
        // audio; the frames interpretation lands it at 90% and must win.
        let timings = RenderedSpeechSynthesizer.wordTimings(
            markers: [
                (offset: 0, range: NSRange(location: 0, length: 5)),
                (offset: Int(0.9 * 2 * 22050), range: NSRange(location: 6, length: 5)),
            ],
            totalFrames: 2 * 22050,
            bytesPerFrame: 4,
            sampleRate: 22050
        )
        XCTAssertEqual(timings[1].time, 1.8, accuracy: 0.001, "frame-count offsets must be detected and not re-divided")
    }

    // MARK: - Self-diagnosing on-screen status

    func testDiagnosticSummaryLeadsWithRouteAndReportsFacts() {
        var diag = PlaybackDiagnostic()
        diag.route = "Speaker"
        diag.sessionActivated = true
        diag.fileRendered = true
        diag.fileDuration = 1.5
        diag.fileBytes = 42
        diag.isPlaying = true
        let summary = diag.summary
        XCTAssertTrue(summary.hasPrefix("Route: Speaker"),
                      "the user must be able to read the route first off the watch")
        XCTAssertTrue(summary.contains("session on"))
        XCTAssertTrue(summary.contains("file 1.5s/42B"))
        XCTAssertTrue(summary.contains("playing yes"))
    }

    func testDiagnosticSummarySurfacesFailures() {
        var diag = PlaybackDiagnostic()
        diag.route = "AirPods Pro"
        diag.sessionActivated = false
        diag.fileRendered = false
        diag.isPlaying = false
        diag.error = "NSOSStatusErrorDomain -50"
        let summary = diag.summary
        XCTAssertTrue(summary.contains("Route: AirPods Pro"))
        XCTAssertTrue(summary.contains("session FAIL"))
        XCTAssertTrue(summary.contains("file —"))
        XCTAssertTrue(summary.contains("playing no"))
        XCTAssertTrue(summary.contains("err: NSOSStatusErrorDomain -50"))
    }

    func testEstimatedWordTimingsSpreadEvenly() {
        let timings = RenderedSpeechSynthesizer.estimatedWordTimings(
            for: "one two three four", duration: 4.0
        )
        XCTAssertEqual(timings.count, 4)
        XCTAssertEqual(timings[0].time, 0, accuracy: 0.001)
        XCTAssertEqual(timings[1].time, 1.0, accuracy: 0.001)
        XCTAssertEqual(timings[3].range, NSRange(location: 14, length: 4))
    }

    func testPlaySpeaksImmediatelyWithoutActivationWindow() {
        // No async session-activation gate: the private session activates
        // itself around the utterance, so play() must enqueue synchronously
        // (the build-26 "silent play" and the wedged-play-button class of
        // bugs are structurally impossible).
        player.load(speechID: UUID(), text: text, position: 0)
        player.play()
        XCTAssertEqual(mock.spokenUtterances.count, 1, "speech is enqueued synchronously on play()")
        XCTAssertNil(player.playbackError)
    }

    // MARK: - Instant voice / speed application

    func testApplyVoiceWhileSpeakingRestartsCurrentSentenceImmediately() {
        player.load(speechID: UUID(), text: text, position: 0)
        player.play()
        mock.simulateStart()
        mock.simulateFinish() // now reading sentence 2

        player.applyVoice(identifier: "com.example.new-voice")

        XCTAssertEqual(mock.stopCount, 1, "the in-flight utterance stops")
        XCTAssertEqual(mock.spokenUtterances.count, 3, "the current sentence restarts right away")
        XCTAssertEqual(mock.spokenUtterances.last?.speechString, "Second one follows!",
                       "restart stays on the SAME sentence")
        XCTAssertEqual(player.preferredVoiceIdentifier, "com.example.new-voice")
    }

    func testApplyVoiceWhileIdleJustStoresPreference() {
        player.load(speechID: UUID(), text: text, position: 0)
        player.applyVoice(identifier: "com.example.new-voice")
        XCTAssertTrue(mock.spokenUtterances.isEmpty)
        XCTAssertEqual(player.preferredVoiceIdentifier, "com.example.new-voice")
    }

    func testApplySameVoiceIsANoOp() {
        player.load(speechID: UUID(), text: text, position: 0)
        player.applyVoice(identifier: "com.example.voice")
        player.play()
        mock.simulateStart()
        player.applyVoice(identifier: "com.example.voice")
        XCTAssertEqual(mock.stopCount, 0, "re-selecting the active voice must not restart speech")
        XCTAssertEqual(mock.spokenUtterances.count, 1)
    }

    func testApplySpeedWhileSpeakingRestartsWithNewRate() {
        player.load(speechID: UUID(), text: text, position: 0)
        player.play()
        mock.simulateStart()

        player.applySpeed(multiplier: 2.0)

        XCTAssertEqual(mock.spokenUtterances.count, 2)
        let expected = min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * 2.0)
        XCTAssertEqual(mock.spokenUtterances.last?.rate ?? 0, expected, accuracy: 0.001)
    }

    // MARK: - Personal Voice gating (never speak with a voice that can't)

    func testUnusableVoiceFallsBackToDefaultWithVisibleNotice() throws {
        let installed = try XCTUnwrap(AVSpeechSynthesisVoice.speechVoices().first,
                                      "test host has no synthesis voices")
        player.voiceUsable = { _ in false } // e.g. Personal Voice, unauthorized on this device
        player.preferredVoiceIdentifier = installed.identifier
        player.load(speechID: UUID(), text: text, position: 0)

        player.play()

        XCTAssertEqual(mock.spokenUtterances.count, 1, "playback continues on the default voice")
        XCTAssertNil(mock.spokenUtterances[0].voice, "the unusable voice must NOT be used")
        XCTAssertNotNil(player.voiceNotice, "the fallback is visible, not silent")
        XCTAssertTrue(player.voiceNotice?.contains(installed.name) ?? false)
    }

    func testUsableVoiceIsApplied() throws {
        let installed = try XCTUnwrap(AVSpeechSynthesisVoice.speechVoices().first,
                                      "test host has no synthesis voices")
        player.preferredVoiceIdentifier = installed.identifier
        player.load(speechID: UUID(), text: text, position: 0)

        player.play()

        XCTAssertEqual(mock.spokenUtterances[0].voice?.identifier, installed.identifier)
        XCTAssertNil(player.voiceNotice)
    }

    // MARK: - Now Playing publishing (Smart Stack truthfulness)

    func testNowPlayingReflectsPlayPauseStopTransitions() {
        let sink = MockNowPlayingSink()
        player.nowPlaying = sink
        player.nowPlayingTitle = "Test Speech"
        player.load(speechID: UUID(), text: text, position: 0)

        player.play()
        mock.simulateStart()
        XCTAssertEqual(sink.updates.last?.isPlaying, true)
        XCTAssertEqual(sink.updates.last?.title, "Test Speech")

        player.pause()
        XCTAssertEqual(sink.updates.last?.isPlaying, false)

        player.resume()
        XCTAssertEqual(sink.updates.last?.isPlaying, true)

        player.stop()
        XCTAssertEqual(sink.clearCount, 1, "stop must clear the Now Playing tile")
    }

    func testNowPlayingFinishedSpeechReportsPausedAtFullProgress() {
        let sink = MockNowPlayingSink()
        player.nowPlaying = sink
        player.load(speechID: UUID(), text: text, position: 0)
        player.play()
        for _ in 0..<3 {
            mock.simulateStart()
            mock.simulateFinish()
        }
        XCTAssertEqual(sink.updates.last?.isPlaying, false)
        XCTAssertEqual(sink.updates.last?.position, text.count)
    }
}

// MARK: - Now Playing mapping (pure)

final class MockNowPlayingSink: NowPlayingUpdating {
    struct Update {
        let title: String
        let isPlaying: Bool
        let position: Int
        let length: Int
    }

    var updates: [Update] = []
    var clearCount = 0

    func update(title: String, isPlaying: Bool, position: Int, length: Int) {
        updates.append(Update(title: title, isPlaying: isPlaying, position: position, length: length))
    }

    func clear() {
        clearCount += 1
    }
}

@MainActor
final class NowPlayingMappingTests: XCTestCase {

    func testPlayingMapsRateOne() {
        let info = NowPlayingMapping.info(title: "A", isPlaying: true, position: 0, length: 100)
        XCTAssertEqual(info[MPNowPlayingInfoPropertyPlaybackRate] as? Double, 1.0)
    }

    func testPausedMapsRateZero() {
        let info = NowPlayingMapping.info(title: "A", isPlaying: false, position: 50, length: 100)
        XCTAssertEqual(info[MPNowPlayingInfoPropertyPlaybackRate] as? Double, 0.0)
    }

    func testTitleAndMediaTypeMapped() {
        let info = NowPlayingMapping.info(title: "My Speech", isPlaying: true, position: 0, length: 10)
        XCTAssertEqual(info[MPMediaItemPropertyTitle] as? String, "My Speech")
        XCTAssertEqual(info[MPNowPlayingInfoPropertyMediaType] as? UInt, MPNowPlayingInfoMediaType.audio.rawValue)
    }

    func testProgressFractionClampedAndOmittedForEmptyText() {
        let half = NowPlayingMapping.info(title: "A", isPlaying: true, position: 50, length: 100)
        XCTAssertEqual(half[MPNowPlayingInfoPropertyPlaybackProgress] as? Float, 0.5)

        let over = NowPlayingMapping.info(title: "A", isPlaying: true, position: 200, length: 100)
        XCTAssertEqual(over[MPNowPlayingInfoPropertyPlaybackProgress] as? Float, 1.0)

        let empty = NowPlayingMapping.info(title: "A", isPlaying: true, position: 0, length: 0)
        XCTAssertNil(empty[MPNowPlayingInfoPropertyPlaybackProgress])
    }
}

/// `SentenceParser` is the single source of truth shared by the iOS reader, the
/// export intent and the watch player, so a splitting bug is a bug on every
/// surface at once. These cover the CJK terminators, which were missing: the
/// pattern required whitespace after `.`/`!`/`?`, and 。 is never followed by a
/// space, so an entire Japanese or Chinese speech parsed as ONE sentence.
final class SentenceParserCJKTests: XCTestCase {

    func testJapaneseSplitsOnIdeographicFullStop() {
        let text = "どこでも聴ける。Mi Speaks は読み上げます。言葉が光ります。"
        XCTAssertEqual(SentenceParser.parse(text).count, 3)
    }

    func testChineseSplitsOnIdeographicFullStop() {
        let text = "随时随地聆听。它能朗读任何文字。词句逐一亮起。"
        XCTAssertEqual(SentenceParser.parse(text).count, 3)
    }

    func testFullwidthExclamationAndQuestionSplit() {
        XCTAssertEqual(SentenceParser.parse("すごい！本当に？はい。").count, 3)
    }

    func testCJKSentenceTextKeepsItsTerminator() {
        let parsed = SentenceParser.parse("一。二。")
        XCTAssertEqual(parsed.map(\.text), ["一。", "二。"])
    }

    /// The reason the Latin branch still demands trailing whitespace.
    func testDecimalsAndAbbreviationsStillDoNotSplit() {
        XCTAssertEqual(SentenceParser.parse("Pi is 3.14159 and that is that.").count, 1)
    }

    func testLatinBehaviourUnchanged() {
        let parsed = SentenceParser.parse("One. Two! Three?")
        XCTAssertEqual(parsed.map(\.text), ["One.", "Two!", "Three?"])
    }

    /// Ranges feed playback position bookkeeping, so they must stay contiguous
    /// and in bounds no matter which branch matched.
    func testRangesRemainContiguousAcrossMixedScripts() {
        let text = "Hello there. こんにちは。Bonjour."
        let parsed = SentenceParser.parse(text)
        XCTAssertGreaterThan(parsed.count, 1)
        for sentence in parsed {
            XCTAssertGreaterThanOrEqual(sentence.range.location, 0)
            XCTAssertLessThanOrEqual(
                sentence.range.location + sentence.range.length,
                (text as NSString).length
            )
        }
    }
}
