//
//  PreparedAudioTests.swift
//  Mi SpeaksTests
//
//  Offline preparation: the keying that decides when prepared audio is still
//  valid, and the buffer honouring it. These matter because serving a clip
//  rendered from text the user has since edited, or in a voice they have since
//  changed, would be worse than re-rendering.
//

import XCTest
@testable import Mi_Speaks

@MainActor
final class PreparedAudioStoreTests: XCTestCase {

    private let speechID = UUID()

    override func tearDownWithError() throws {
        PreparedAudioStore.removeAll()
    }

    func testKeyChangesWithTheText() {
        let a = PreparedAudioStore.key(speechID: speechID, voice: "af_heart", text: "One.")
        let b = PreparedAudioStore.key(speechID: speechID, voice: "af_heart", text: "Two.")
        XCTAssertNotEqual(a, b, "edited text must not reuse audio of the old text")
    }

    func testKeyChangesWithTheVoice() {
        let a = PreparedAudioStore.key(speechID: speechID, voice: "af_heart", text: "One.")
        let b = PreparedAudioStore.key(speechID: speechID, voice: "bm_george", text: "One.")
        XCTAssertNotEqual(a, b, "a different voice is different audio")
    }

    func testKeyChangesWithTheSpeech() {
        let a = PreparedAudioStore.key(speechID: UUID(), voice: "af_heart", text: "One.")
        let b = PreparedAudioStore.key(speechID: UUID(), voice: "af_heart", text: "One.")
        XCTAssertNotEqual(a, b)
    }

    func testKeyIsStableForTheSameInputs() {
        // Stability across launches is the whole point; `hashValue` would not
        // give it.
        let a = PreparedAudioStore.key(speechID: speechID, voice: "af_heart", text: "Hello.")
        let b = PreparedAudioStore.key(speechID: speechID, voice: "af_heart", text: "Hello.")
        XCTAssertEqual(a, b)
    }

    func testKeyIsFilenameSafeForBlendedVoices() {
        let key = PreparedAudioStore.key(
            speechID: speechID, voice: "af_heart,am_michael", text: "Hi."
        )
        XCTAssertFalse(key.contains(","), "a comma in a path component invites trouble")
        XCTAssertFalse(key.contains("/"))
    }

    func testManifestRoundTrip() throws {
        let key = PreparedAudioStore.key(speechID: speechID, voice: "af_heart", text: "Hi.")
        let manifest = PreparedAudioStore.Manifest(
            textHash: PreparedAudioStore.hash("Hi."),
            voice: "af_heart",
            entries: [.init(
                index: 0, duration: 1.5,
                words: [SpokenWord(range: NSRange(location: 0, length: 2), start: 0, end: 1.5)]
            )]
        )
        try PreparedAudioStore.save(manifest, for: key)
        XCTAssertEqual(PreparedAudioStore.manifest(for: key), manifest)
        XCTAssertEqual(PreparedAudioStore.preparedCount(for: key), 1)
    }

    func testAClipWithoutItsAudioFileIsNotOffered() throws {
        // The manifest can outlive the audio if storage was cleared; handing
        // back a clip whose file is gone would stall playback on a missing URL.
        let key = PreparedAudioStore.key(speechID: speechID, voice: "af_heart", text: "Hi.")
        let manifest = PreparedAudioStore.Manifest(
            textHash: "x", voice: "af_heart",
            entries: [.init(index: 0, duration: 1, words: [])]
        )
        try PreparedAudioStore.save(manifest, for: key)
        XCTAssertNil(PreparedAudioStore.clip(for: key, index: 0, manifest: manifest))
    }

    func testPruneDropsPreparationsForDeletedSpeeches() throws {
        let live = UUID()
        let dead = UUID()
        let liveKey = PreparedAudioStore.key(speechID: live, voice: "af_heart", text: "a")
        let deadKey = PreparedAudioStore.key(speechID: dead, voice: "af_heart", text: "a")
        let manifest = PreparedAudioStore.Manifest(textHash: "a", voice: "af_heart", entries: [])
        try PreparedAudioStore.save(manifest, for: liveKey)
        try PreparedAudioStore.save(manifest, for: deadKey)

        PreparedAudioStore.prune(keeping: [live])

        XCTAssertNotNil(PreparedAudioStore.manifest(for: liveKey))
        XCTAssertNil(PreparedAudioStore.manifest(for: deadKey))
    }
}

/// The buffer must use prepared audio instead of rendering — and, critically,
/// must do so even when rendering is forbidden, since that is what makes a
/// locked screen survivable.
@MainActor
final class PreparedAudioBufferTests: XCTestCase {

    private final class CountingEngine: SpeechEngine {
        let identifier = "counting"
        let requiresPrerendering = true
        var canRenderNow = true
        private(set) var renderCount = 0

        func render(sentence: String, voice: String, rate: Float, to url: URL) throws -> RenderedClip {
            guard canRenderNow else { throw SpeechEngineError.notPermittedRightNow }
            renderCount += 1
            FileManager.default.createFile(atPath: url.path, contents: Data("x".utf8))
            return RenderedClip(sentenceIndex: 0, url: url, duration: 1, words: [])
        }
    }

    private let speechID = UUID()
    private let sentences = ["One.", "Two.", "Three."]
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("prep-buffer-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        PreparedAudioStore.removeAll()
        try? FileManager.default.removeItem(at: directory)
    }

    /// Write real clip files so the store offers them.
    private func makePrepared(voice: String, text: String) throws -> String {
        let key = PreparedAudioStore.key(speechID: speechID, voice: voice, text: text)
        try PreparedAudioStore.prepare(key)
        var entries: [PreparedAudioStore.Manifest.Entry] = []
        for index in sentences.indices {
            let url = PreparedAudioStore.clipURL(for: key, index: index)
            FileManager.default.createFile(atPath: url.path, contents: Data("audio".utf8))
            entries.append(.init(index: index, duration: 2, words: []))
        }
        try PreparedAudioStore.save(
            .init(textHash: PreparedAudioStore.hash(text), voice: voice, entries: entries),
            for: key
        )
        return key
    }

    func testPreparedClipsAreUsedInsteadOfRendering() throws {
        let text = sentences.joined(separator: " ")
        let key = try makePrepared(voice: "af_heart", text: text)
        let engine = CountingEngine()
        let buffer = RenderAheadBuffer(
            engine: engine, directory: directory,
            configuration: .init(lookaheadSeconds: 10, maxClipsAhead: 5, retainBehind: 1),
            scheduler: ImmediateRenderScheduler()
        )

        buffer.begin(.init(
            speechID: speechID, sentences: sentences, voice: "af_heart",
            rate: 1, preparedKey: key
        ))

        XCTAssertNotNil(buffer.clip(at: 0))
        XCTAssertEqual(engine.renderCount, 0, "prepared audio should cost no renders")
    }

    func testPreparedClipsWorkEvenWhenRenderingIsForbidden() throws {
        // The whole point of preparing: a locked screen cannot render, but it
        // can still play what is already on disk.
        let text = sentences.joined(separator: " ")
        let key = try makePrepared(voice: "af_heart", text: text)
        let engine = CountingEngine()
        engine.canRenderNow = false
        let buffer = RenderAheadBuffer(
            engine: engine, directory: directory,
            configuration: .init(lookaheadSeconds: 10, maxClipsAhead: 5, retainBehind: 1),
            scheduler: ImmediateRenderScheduler()
        )

        buffer.begin(.init(
            speechID: speechID, sentences: sentences, voice: "af_heart",
            rate: 1, preparedKey: key
        ))

        XCTAssertNotNil(buffer.clip(at: 0), "prepared audio needs no permission")
        XCTAssertTrue(buffer.canMakeProgress)
    }

    func testAKeyForDifferentTextDoesNotMatchPreparedAudio() throws {
        let key = try makePrepared(voice: "af_heart", text: sentences.joined(separator: " "))
        _ = key
        let staleKey = PreparedAudioStore.key(
            speechID: speechID, voice: "af_heart", text: "completely different text"
        )
        let engine = CountingEngine()
        let buffer = RenderAheadBuffer(
            engine: engine, directory: directory,
            configuration: .init(lookaheadSeconds: 10, maxClipsAhead: 5, retainBehind: 1),
            scheduler: ImmediateRenderScheduler()
        )

        buffer.begin(.init(
            speechID: speechID, sentences: sentences, voice: "af_heart",
            rate: 1, preparedKey: staleKey
        ))

        XCTAssertGreaterThan(
            engine.renderCount, 0,
            "edited text must re-render rather than serve the old audio"
        )
    }
}

/// Three dead ends the user hit in one sitting: Stop appeared to do nothing, a
/// finished or in-progress preparation followed them onto a different document,
/// and a failure offered no way to try again.
@MainActor
final class PreparerLifecycleTests: XCTestCase {

    /// Stop has to change what the row says immediately. The render loop can
    /// only exit at a sentence boundary — the engine is shared with the reader
    /// and cancelling it would abort the reader's render too — so the phase is
    /// the only thing that can respond at once.
    func testCancelMovesOutOfPreparingAtOnce() {
        let preparer = DocumentPreparer()
        preparer.setPhaseForTesting(.preparing(done: 41, total: 900))
        preparer.cancel()
        XCTAssertEqual(preparer.phase, .paused(done: 41, total: 900))
        XCTAssertFalse(preparer.isRunning)
    }

    /// Switching documents must not carry the old one's progress across.
    func testResetForgetsTheDocument() {
        let preparer = DocumentPreparer()
        for phase in [DocumentPreparer.Phase.preparing(done: 3, total: 10),
                      .finished(clips: 10),
                      .failed("boom"),
                      .paused(done: 2, total: 10)] {
            preparer.setPhaseForTesting(phase)
            preparer.reset()
            XCTAssertEqual(preparer.phase, .idle, "\(phase) survived a document switch")
        }
    }

    /// Resume and Try again both call `prepare`, which refuses while something
    /// is already running — so a paused or failed run must not look running,
    /// or neither button would do anything.
    func testPausedAndFailedAreNotRunning() {
        let preparer = DocumentPreparer()
        preparer.setPhaseForTesting(.paused(done: 5, total: 20))
        XCTAssertFalse(preparer.isRunning, "Resume would be refused")
        preparer.setPhaseForTesting(.failed("boom"))
        XCTAssertFalse(preparer.isRunning, "Try again would be refused")
    }
}
