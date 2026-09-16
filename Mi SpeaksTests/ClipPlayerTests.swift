//
//  ClipPlayerTests.swift
//  Mi SpeaksTests
//
//  Clip sequencing, seeking and stall behaviour, driven through a fake audio
//  output so nothing is played. These are the cases that decide whether a
//  reader keeps its place, and none of them are observable from a real
//  playback test.
//

import AVFoundation
import XCTest
@testable import Mi_Speaks

// MARK: - Fakes

private final class FakeOutput: ClipAudioOutput {
    var onFinish: (() -> Void)?
    private(set) var played: [URL] = []
    private(set) var stopCount = 0
    private(set) var pauseCount = 0
    private(set) var resumeCount = 0
    var rate: Float = 1
    var isPlaying = false
    var currentTime: TimeInterval = 0
    /// Set to make `play` throw, standing in for an unreadable clip.
    var failNext = false

    /// Where each `play` was asked to begin, so a within-unit start is
    /// observable.
    private(set) var playedAt: [TimeInterval] = []

    func play(url: URL, rate: Float, at time: TimeInterval) throws {
        if failNext {
            failNext = false
            throw SpeechEngineError.renderFailed("unreadable")
        }
        played.append(url)
        playedAt.append(time)
        self.rate = rate
        isPlaying = true
        currentTime = time
    }
    func pause() { pauseCount += 1; isPlaying = false }
    func resume() { resumeCount += 1; isPlaying = true }
    func stop() { stopCount += 1; isPlaying = false }
    func set(rate newRate: Float) { rate = newRate }

    /// Pretend the clip played to its end.
    func finish() {
        isPlaying = false
        onFinish?()
    }
}

private final class StubEngine: SpeechEngine {
    let identifier = "stub"
    let requiresPrerendering = true
    var canRenderNow = true
    var clipDuration: TimeInterval = 2
    /// Sentences held back, to simulate a buffer that has not caught up.
    var withhold: Set<String> = []

    func render(sentence: String, voice: String, rate: Float, to url: URL) throws -> RenderedClip {
        if withhold.contains(sentence) { throw SpeechEngineError.renderFailed("withheld") }
        FileManager.default.createFile(atPath: url.path, contents: Data("x".utf8))
        return RenderedClip(
            sentenceIndex: 0, url: url, duration: clipDuration,
            words: [
                SpokenWord(range: NSRange(location: 0, length: 3), start: 0, end: clipDuration / 2),
                SpokenWord(range: NSRange(location: 4, length: 4), start: clipDuration / 2, end: clipDuration),
            ]
        )
    }
}

@MainActor
final class ClipPlayerTests: XCTestCase {

    private var directory: URL!
    private var engine: StubEngine!
    private var buffer: RenderAheadBuffer!
    private var output: FakeOutput!
    private var player: ClipPlayer!

    private var sentences: [String] = []
    private var sentenceEvents: [Int] = []
    private var wordEvents: [NSRange?] = []
    private var stateEvents: [(Bool, Bool)] = []
    private var finishedCount = 0
    private var stalledCount = 0

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("clip-tests-\(UUID().uuidString)")
        sentences = (0..<8).map { "Sentence \($0) here." }
        engine = StubEngine()
        buffer = RenderAheadBuffer(
            engine: engine,
            directory: directory,
            configuration: .init(lookaheadSeconds: 6, maxClipsAhead: 4, retainBehind: 1),
            scheduler: ImmediateRenderScheduler()
        )
        output = FakeOutput()
        sentenceEvents = []; wordEvents = []; stateEvents = []
        finishedCount = 0; stalledCount = 0
        player = ClipPlayer(
            buffer: buffer,
            output: output,
            callbacks: .init(
                onSentenceChanged: { [weak self] in self?.sentenceEvents.append($0) },
                onWordChanged: { [weak self] in self?.wordEvents.append($0) },
                onStateChanged: { [weak self] in self?.stateEvents.append(($0, $1)) },
                onFinished: { [weak self] in self?.finishedCount += 1 },
                onStalled: { [weak self] in self?.stalledCount += 1 }
            )
        )
    }

    override func tearDown() async throws {
        player.stop()
        try? FileManager.default.removeItem(at: directory)
    }

    private func start(at index: Int = 0, rate: Float = 1) {
        player.start(
            speechID: UUID(), sentences: sentences, at: index, voice: "af_heart", rate: rate
        )
    }

    // MARK: - Transport

    func testStartPlaysTheFirstClipAndReportsState() {
        start()
        XCTAssertEqual(output.played.count, 1)
        XCTAssertTrue(player.isPlaying)
        XCTAssertFalse(player.isPaused)
        XCTAssertEqual(stateEvents.first?.0, true)
        XCTAssertEqual(sentenceEvents.first, 0)
    }

    func testStartingPartWayThroughBeginsThere() {
        start(at: 3)
        XCTAssertEqual(player.sentenceIndex, 3)
        XCTAssertEqual(sentenceEvents.first, 3)
    }

    func testStartClampsAnOutOfRangeIndex() {
        start(at: 999)
        XCTAssertEqual(player.sentenceIndex, sentences.count - 1)
    }

    func testFinishingAClipAdvancesToTheNextSentence() {
        start()
        output.finish()
        XCTAssertEqual(player.sentenceIndex, 1)
        XCTAssertEqual(output.played.count, 2)
        XCTAssertTrue(sentenceEvents.contains(1))
    }

    func testReachingTheEndFinishesRatherThanLooping() {
        start(at: sentences.count - 1)
        output.finish()
        XCTAssertEqual(finishedCount, 1)
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(stateEvents.last?.0, false)
    }

    func testPauseAndResumeDoNotRestartTheClip() {
        start()
        let playedBefore = output.played.count
        player.pause()
        XCTAssertTrue(player.isPaused)
        XCTAssertEqual(output.pauseCount, 1)
        player.resume()
        XCTAssertFalse(player.isPaused)
        XCTAssertEqual(output.resumeCount, 1)
        XCTAssertEqual(
            output.played.count, playedBefore,
            "resuming must continue the same clip, not start it over"
        )
    }

    func testPauseIsIgnoredWhenNotPlaying() {
        player.pause()
        XCTAssertFalse(player.isPaused)
        XCTAssertEqual(output.pauseCount, 0)
    }

    func testStopClearsEverythingAndDropsTheHighlight() {
        start()
        player.stop()
        XCTAssertFalse(player.isPlaying)
        XCTAssertGreaterThan(output.stopCount, 0)
        XCTAssertEqual(wordEvents.last ?? NSRange(location: 9, length: 9), nil)
        XCTAssertEqual(buffer.bufferedSeconds, 0)
    }

    // MARK: - Seeking

    func testSeekMovesThePlayheadAndPlaysFromThere() {
        start()
        player.seek(to: 4)
        XCTAssertEqual(player.sentenceIndex, 4)
        XCTAssertTrue(sentenceEvents.contains(4))
        XCTAssertGreaterThanOrEqual(output.played.count, 2)
    }

    func testSeekWhilePausedDoesNotStartPlaying() {
        start()
        player.pause()
        let playedBefore = output.played.count
        player.seek(to: 5)
        XCTAssertEqual(player.sentenceIndex, 5)
        XCTAssertEqual(
            output.played.count, playedBefore,
            "seeking while paused should move the place, not resume playback"
        )
    }

    func testSeekClampsToTheDocument() {
        start()
        player.seek(to: -5)
        XCTAssertEqual(player.sentenceIndex, 0)
        player.seek(to: 10_000)
        XCTAssertEqual(player.sentenceIndex, sentences.count - 1)
    }

    func testSeekClearsTheHighlightSoItCannotPointIntoTheOldSentence() {
        start()
        output.currentTime = 0.1
        player.seek(to: 2)
        XCTAssertNil(wordEvents.last ?? NSRange(location: 0, length: 1))
    }

    // MARK: - Rate

    func testRateAppliesToPlaybackWithoutReRendering() {
        start(rate: 1.5)
        XCTAssertEqual(output.rate, 1.5)
        let renderedBefore = output.played.count
        player.set(rate: 2.0)
        XCTAssertEqual(output.rate, 2.0)
        XCTAssertEqual(
            output.played.count, renderedBefore,
            "changing speed must not re-render or restart anything"
        )
    }

    // MARK: - Stalling

    /// A render in flight is NOT a failure, and the two must not look the
    /// same to the player: one is worth waiting for, the other never arrives.
    private func makeManualPlayer() -> ManualRenderScheduler {
        let scheduler = ManualRenderScheduler()
        buffer = RenderAheadBuffer(
            engine: engine,
            directory: directory,
            configuration: .init(lookaheadSeconds: 6, maxClipsAhead: 4, retainBehind: 1),
            scheduler: scheduler
        )
        player = ClipPlayer(
            buffer: buffer,
            output: output,
            callbacks: .init(
                onSentenceChanged: { [weak self] in self?.sentenceEvents.append($0) },
                onWordChanged: { [weak self] in self?.wordEvents.append($0) },
                onStateChanged: { [weak self] in self?.stateEvents.append(($0, $1)) },
                onFinished: { [weak self] in self?.finishedCount += 1 },
                onStalled: { [weak self] in self?.stalledCount += 1 }
            )
        )
        return scheduler
    }

    func testWaitsQuietlyWhileARenderIsStillInFlight() {
        let scheduler = makeManualPlayer()
        start()                 // nothing rendered yet — the work is queued
        XCTAssertTrue(player.isStalled)
        XCTAssertEqual(
            stalledCount, 0,
            "a render that is still running is worth waiting for, not a stall"
        )
        XCTAssertGreaterThan(scheduler.pendingCount, 0)
    }

    func testPlaysAutomaticallyOnceTheRenderLands() {
        let scheduler = makeManualPlayer()
        start()
        XCTAssertTrue(player.isStalled)
        XCTAssertTrue(output.played.isEmpty)

        scheduler.step()        // the first sentence finishes rendering

        XCTAssertFalse(player.isStalled)
        XCTAssertEqual(
            output.played.count, 1,
            "the player should pick up by itself when the clip lands"
        )
    }

    func testReportsAStallWhenRenderingIsNotPermitted() {
        // The real case: the app is backgrounded, so nothing more can ever be
        // rendered, and waiting forever would leave the reader silent with no
        // explanation.
        let scheduler = makeManualPlayer()
        start()
        scheduler.step()        // sentence 0 lands and plays
        XCTAssertEqual(output.played.count, 1)

        engine.canRenderNow = false
        scheduler.drain()       // the queued render runs and finds it may not
        output.finish()         // advance to sentence 1, which cannot render

        XCTAssertTrue(player.isStalled)
        XCTAssertEqual(stalledCount, 1)
    }

    func testABackgroundedRenderIsRetriedRatherThanPoisoned() {
        // A render abandoned for lack of permission must NOT be remembered as
        // a failure: backgrounding once would otherwise leave those sentences
        // permanently unrenderable for the rest of the session.
        let scheduler = makeManualPlayer()
        start()
        scheduler.step()
        engine.canRenderNow = false
        scheduler.drain()
        output.finish()
        XCTAssertTrue(player.isStalled)

        engine.canRenderNow = true
        buffer.engineAvailabilityChanged()
        scheduler.drain()

        XCTAssertFalse(player.isStalled, "sentence 1 should have been retried")
        XCTAssertEqual(output.played.count, 2)
    }

    func testAPermanentlyFailingSentenceIsNotWaitedOnForever() {
        // A sentence the engine rejects outright is recorded as failed and
        // skipped, so the buffer has nothing left to do and the player is told
        // rather than hanging on it.
        engine.withhold = Set(sentences.dropFirst(1))
        start()
        output.finish()
        XCTAssertTrue(player.isStalled)
        XCTAssertEqual(stalledCount, 1)
    }

    func testAnUnplayableClipIsSkippedRatherThanWedgingTheReader() {
        start()
        output.failNext = true
        output.finish()   // advance to sentence 1, whose play() will throw
        XCTAssertGreaterThanOrEqual(player.sentenceIndex, 2, "should have moved past the bad clip")
        XCTAssertTrue(player.isPlaying)
    }

    // MARK: - Highlight

    func testTheClipReportsTheWordAtAGivenTime() {
        start()
        guard let clip = buffer.clip(at: 0) else { return XCTFail("no clip") }
        XCTAssertEqual(clip.word(at: 0.1)?.range.location, 0)
        XCTAssertEqual(clip.word(at: 1.5)?.range.location, 4)
        XCTAssertNil(clip.word(at: 99))
    }
}

/// Regression guards for the two Studio bugs that showed up in real use:
/// no visible word highlight, and playback stopping after one sentence in the
/// background.
@MainActor
final class StudioPlaybackRegressionTests: XCTestCase {

    func testForegroundStateNotifiesOnEveryTransitionSoTheBufferCanResume() {
        // Nothing reconnected the buffer when the app returned to the
        // foreground, so rendering stopped on the first background trip and
        // never restarted. The buffer is driven by this callback.
        let state = ForegroundState(initiallyActive: true)
        var resumes = 0
        state.onChange = { becameActive in if becameActive { resumes += 1 } }

        state.set(active: false)
        state.set(active: true)
        state.set(active: false)
        state.set(active: true)

        XCTAssertEqual(resumes, 2, "every return to the foreground must be signalled")
    }

    func testABufferDeniedPermissionCanBeRestartedByAnAvailabilitySignal() {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("resume-\(UUID().uuidString)")
        let engine = DenyingEngine()
        let buffer = RenderAheadBuffer(
            engine: engine,
            directory: directory,
            configuration: .init(lookaheadSeconds: 10, maxClipsAhead: 4, retainBehind: 1),
            scheduler: ImmediateRenderScheduler()
        )
        defer { try? FileManager.default.removeItem(at: directory) }

        engine.canRenderNow = false
        buffer.begin(.init(
            speechID: UUID(), sentences: ["One.", "Two.", "Three."],
            voice: "af_heart", rate: 1
        ))
        XCTAssertNil(buffer.clip(at: 0), "nothing renders while denied")
        XCTAssertFalse(buffer.canMakeProgress)

        engine.canRenderNow = true
        buffer.engineAvailabilityChanged()

        XCTAssertNotNil(buffer.clip(at: 0), "the signal must restart the fill")
    }
}

private final class DenyingEngine: SpeechEngine {
    let identifier = "denying"
    let requiresPrerendering = true
    var canRenderNow = true

    func render(sentence: String, voice: String, rate: Float, to url: URL) throws -> RenderedClip {
        guard canRenderNow else { throw SpeechEngineError.notPermittedRightNow }
        FileManager.default.createFile(atPath: url.path, contents: Data("x".utf8))
        return RenderedClip(sentenceIndex: 0, url: url, duration: 1, words: [])
    }
}
