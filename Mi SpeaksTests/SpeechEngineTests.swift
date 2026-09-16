//
//  SpeechEngineTests.swift
//  Mi SpeaksTests
//
//  The engine seam and the render-ahead buffer, driven by a mock engine so no
//  real audio is synthesized. The behaviours that matter are the ones the
//  Kokoro spike made non-negotiable: never render when the engine says it may
//  not (for a GPU engine that is a terminated process, not a failed call), and
//  never let the cache grow without bound.
//

import AVFoundation
import XCTest
@testable import Mi_Speaks

// MARK: - Mock

private final class MockEngine: SpeechEngine {
    let identifier = "mock"
    var requiresPrerendering = true
    var canRenderNow = true

    /// Seconds of "audio" per rendered sentence.
    var clipDuration: TimeInterval = 3
    var failingIndices: Set<String> = []
    private(set) var rendered: [String] = []
    private(set) var cancelCount = 0
    var onRender: ((String) -> Void)?

    func render(sentence: String, voice: String, rate: Float, to url: URL) throws -> RenderedClip {
        if failingIndices.contains(sentence) { throw SpeechEngineError.renderFailed("mock") }
        rendered.append(sentence)
        onRender?(sentence)
        // The buffer only reads url/duration/words, so an empty file is enough.
        FileManager.default.createFile(atPath: url.path, contents: Data("mock".utf8))
        return RenderedClip(
            sentenceIndex: 0,
            url: url,
            duration: clipDuration,
            words: [SpokenWord(range: NSRange(location: 0, length: 3), start: 0, end: clipDuration)]
        )
    }

    func cancelRendering() { cancelCount += 1 }
}

// MARK: - Buffer

@MainActor
final class RenderAheadBufferTests: XCTestCase {

    private var directory: URL!
    private var engine: MockEngine!
    private var buffer: RenderAheadBuffer!

    private let sentences = (0..<40).map { "Sentence number \($0)." }

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("render-tests-\(UUID().uuidString)")
        engine = MockEngine()
        buffer = RenderAheadBuffer(
            engine: engine,
            directory: directory,
            configuration: .init(lookaheadSeconds: 12, maxClipsAhead: 10, retainBehind: 2),
            scheduler: ImmediateRenderScheduler()
        )
    }

    override func tearDown() async throws {
        buffer.stop()
        try? FileManager.default.removeItem(at: directory)
    }

    private func request(voice: String = "Samantha") -> RenderAheadBuffer.Request {
        RenderAheadBuffer.Request(
            speechID: UUID(), sentences: sentences, voice: voice, rate: 1.0
        )
    }

    /// Tapping a new spot while a render is in flight must render the new
    /// spot once that render finishes.
    ///
    /// On device this stuck the reader until Play was pressed again: the seek's
    /// `begin()` found a render in flight and scheduled nothing, and the
    /// in-flight render, finding itself stale, discarded its result and
    /// returned WITHOUT pumping — so nothing ever asked for the new position.
    func testSeekWhileARenderIsInFlightRendersTheNewPosition() {
        let scheduler = ManualRenderScheduler()
        let seekable = RenderAheadBuffer(
            engine: engine,
            directory: directory,
            configuration: .init(lookaheadSeconds: 12, maxClipsAhead: 10, retainBehind: 2),
            scheduler: scheduler
        )
        defer { seekable.stop() }
        let req = request()

        seekable.begin(req, startingAt: 0)
        XCTAssertEqual(scheduler.pendingCount, 1, "sentence 0 is in flight")

        // The tap: jump far ahead while sentence 0 is still rendering.
        seekable.begin(req, startingAt: 30)

        // Sentence 0 finishes (stale) and everything it queues runs.
        scheduler.drain()

        XCTAssertNotNil(
            seekable.clip(at: 30),
            "the tapped position was never rendered — rendered: \(engine.rendered)"
        )
        XCTAssertNil(seekable.clip(at: 0), "the stale render must not land in the new buffer")
    }

    func testFillsAheadUpToTheLookaheadWindow() {
        buffer.begin(request())
        // 12s window at 3s per clip = 4 clips.
        XCTAssertEqual(engine.rendered.count, 4, "rendered \(engine.rendered)")
        XCTAssertNotNil(buffer.clip(at: 0))
        XCTAssertNotNil(buffer.clip(at: 3))
        XCTAssertNil(buffer.clip(at: 4), "should stop once the window is full")
    }

    func testBufferedSecondsReportsContiguousAudioFromThePlayhead() {
        buffer.begin(request())
        XCTAssertEqual(buffer.bufferedSeconds, 12, accuracy: 0.001)
    }

    func testStartingPartWayThroughRendersFromThere() {
        buffer.begin(request(), startingAt: 10)
        XCTAssertNil(buffer.clip(at: 0))
        XCTAssertNotNil(buffer.clip(at: 10))
        XCTAssertTrue(engine.rendered.allSatisfy { $0.contains("1") })
    }

    func testAdvancingTopsTheBufferUpAgain() {
        buffer.begin(request())
        let before = engine.rendered.count
        buffer.advance(to: 2)
        XCTAssertGreaterThan(
            engine.rendered.count, before,
            "moving the playhead forward should pull more sentences in"
        )
        XCTAssertNotNil(buffer.clip(at: 5))
    }

    func testEvictsBehindThePlayheadAndDeletesTheFiles() {
        buffer.begin(request())
        let evicted = buffer.clip(at: 0)
        XCTAssertNotNil(evicted)
        buffer.advance(to: 6)
        XCTAssertNil(buffer.clip(at: 0), "clip 0 is well behind the playhead")
        if let evicted {
            XCTAssertFalse(
                FileManager.default.fileExists(atPath: evicted.url.path),
                "eviction must delete the file, not just forget it — MLX peaks at 1.4GB and the device has no room for a careless cache"
            )
        }
    }

    func testRetainsAShortTailBehindThePlayheadForRewind() {
        buffer.begin(request())
        buffer.advance(to: 3)
        XCTAssertNotNil(buffer.clip(at: 1), "retainBehind = 2 keeps this one")
    }

    // MARK: - The rule that protects the process

    func testRendersNothingWhileTheEngineForbidsIt() {
        engine.canRenderNow = false
        buffer.begin(request())
        XCTAssertTrue(
            engine.rendered.isEmpty,
            "submitting GPU work from the background does not fail politely, it kills the app"
        )
        XCTAssertNil(buffer.clip(at: 0))
    }

    func testResumesWhenRenderingBecomesLegalAgain() {
        engine.canRenderNow = false
        buffer.begin(request())
        XCTAssertTrue(engine.rendered.isEmpty)

        engine.canRenderNow = true
        buffer.engineAvailabilityChanged()
        XCTAssertEqual(engine.rendered.count, 4)
    }

    func testLosingPermissionMidRunCancelsTheEngine() {
        buffer.begin(request())
        engine.canRenderNow = false
        buffer.engineAvailabilityChanged()
        XCTAssertGreaterThan(engine.cancelCount, 0, "the engine should be told to stop")
    }

    // MARK: - Failure and restart

    func testAFailingSentenceDoesNotWedgeTheBuffer() {
        engine.failingIndices = ["Sentence number 1."]
        buffer.begin(request())
        XCTAssertNil(buffer.clip(at: 1), "the failure is recorded")
        XCTAssertNotNil(buffer.clip(at: 2), "and the buffer moves past it")
    }

    func testFailedSentencesAreNotRetriedForever() {
        engine.failingIndices = ["Sentence number 0."]
        buffer.begin(request())
        let attempts = engine.rendered.filter { $0 == "Sentence number 0." }.count
        XCTAssertLessThanOrEqual(attempts, 1, "a doomed sentence must not spin")
    }

    func testBeginningAgainDiscardsTheOldDocument() {
        buffer.begin(request())
        XCTAssertNotNil(buffer.clip(at: 0))
        buffer.begin(request(voice: "Daniel"))
        XCTAssertGreaterThan(engine.cancelCount, 0)
        XCTAssertNotNil(buffer.clip(at: 0), "refilled for the new request")
    }

    func testStopClearsEverything() {
        buffer.begin(request())
        buffer.stop()
        XCTAssertNil(buffer.clip(at: 0))
        XCTAssertEqual(buffer.bufferedSeconds, 0)
    }

    func testMaxClipsAheadCapsShortSentences() {
        engine.clipDuration = 0.1   // 10 clips would only be 1s of audio
        buffer.begin(request())
        XCTAssertLessThanOrEqual(
            engine.rendered.count, 10,
            "maxClipsAhead must stop a document of tiny sentences running away"
        )
    }
}

// MARK: - Timings

@MainActor
final class SystemSpeechEngineTests: XCTestCase {

    func testMarkersBecomeContiguousWordTimings() {
        // Three words, markers at 0 / 1000 / 2000 frames of a 3000-frame clip
        // that lasts 3 seconds.
        let markers: [(frames: Int, range: NSRange)] = [
            (0, NSRange(location: 0, length: 3)),
            (1000, NSRange(location: 4, length: 5)),
            (2000, NSRange(location: 10, length: 4)),
        ]
        let words = SystemSpeechEngine.words(
            from: markers, totalFrames: 3000, duration: 3.0, sentence: "The quick brown"
        )
        XCTAssertEqual(words.count, 3)
        XCTAssertEqual(words[0].start, 0, accuracy: 0.001)
        XCTAssertEqual(words[0].end, 1.0, accuracy: 0.001, "one word ends where the next begins")
        XCTAssertEqual(words[1].start, 1.0, accuracy: 0.001)
        XCTAssertEqual(words[2].end, 3.0, accuracy: 0.001, "the last word runs to the end of the clip")
    }

    func testTimingsAreMonotonicAndCoverTheClip() {
        let markers: [(frames: Int, range: NSRange)] = (0..<10).map {
            ($0 * 100, NSRange(location: $0 * 4, length: 3))
        }
        let words = SystemSpeechEngine.words(
            from: markers, totalFrames: 1000, duration: 5.0, sentence: "x"
        )
        var previous = -1.0
        for word in words {
            XCTAssertGreaterThanOrEqual(word.start, previous)
            XCTAssertGreaterThanOrEqual(word.end, word.start)
            previous = word.start
        }
        XCTAssertEqual(words.last?.end ?? 0, 5.0, accuracy: 0.001)
    }

    func testFallsBackToEstimatedTimingsWhenAVoiceEmitsNoMarkers() {
        // Some voices deliver no willSpeakRange callbacks at all. A drifting
        // highlight beats no highlight.
        let words = SystemSpeechEngine.words(
            from: [], totalFrames: 1000, duration: 4.0, sentence: "One two three four"
        )
        XCTAssertEqual(words.count, 4)
        XCTAssertEqual(words.first?.start ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(words.last?.end ?? 0, 4.0, accuracy: 0.001)
    }

    func testEstimatedTimingsWeightLongerWordsWithMoreTime() {
        let words = SystemSpeechEngine.estimatedWords(
            for: "I extraordinarily", duration: 10
        )
        XCTAssertEqual(words.count, 2)
        let short = words[0].end - words[0].start
        let long = words[1].end - words[1].start
        XCTAssertGreaterThan(long, short * 3, "\"extraordinarily\" should take far longer than \"I\"")
    }

    func testClipReportsTheWordBeingSpokenAtAGivenTime() {
        let clip = RenderedClip(
            sentenceIndex: 0,
            url: URL(fileURLWithPath: "/dev/null"),
            duration: 3,
            words: [
                SpokenWord(range: NSRange(location: 0, length: 3), start: 0, end: 1),
                SpokenWord(range: NSRange(location: 4, length: 5), start: 1, end: 3),
            ]
        )
        XCTAssertEqual(clip.word(at: 0.5)?.range.location, 0)
        XCTAssertEqual(clip.word(at: 1.5)?.range.location, 4)
        XCTAssertNil(clip.word(at: 9), "past the end of the clip")
    }

    func testSystemEngineSpeaksLiveSoItNeedsNoPrerendering() {
        let engine = SystemSpeechEngine()
        XCTAssertFalse(
            engine.requiresPrerendering,
            "AVSpeechSynthesizer is a system service and speaks fine from the background"
        )
        XCTAssertTrue(engine.canRenderNow, "no GPU involved, so no foreground restriction")
    }

    func testEmptyTextIsRejectedBeforeAnySynthesizerIsCreated() {
        let engine = SystemSpeechEngine(
            makeSynthesizer: {
                XCTFail("must not build a synthesizer for empty text")
                return AVSpeechSynthesizer()
            },
            resolveVoice: { _ in nil }
        )
        XCTAssertThrowsError(
            try engine.render(
                sentence: "   ", voice: "Samantha", rate: 1,
                to: FileManager.default.temporaryDirectory.appendingPathComponent("x.caf")
            )
        ) { error in
            XCTAssertEqual(error as? SpeechEngineError, .emptyText)
        }
    }
}
