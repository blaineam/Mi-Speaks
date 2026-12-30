//
//  PreparedAudioTests.swift
//  Mi SpeaksTests
//
//  Offline preparation: when prepared audio is still valid, and the buffer
//  honouring it. Serving a clip rendered from text the user has since edited,
//  or in a voice they have since changed, would be worse than re-rendering —
//  and throwing away an hour of rendering because one word or the splitting
//  changed is nearly as bad.
//

import XCTest
@testable import Mi_Speaks

@MainActor
final class PreparedAudioStoreTests: XCTestCase {

    private let speechID = UUID()

    override func tearDown() async throws {
        PreparedAudioStore.removeAll()
    }

    /// The key identifies the document and voice ONLY. It used to hash the
    /// whole text (and a split generation), so editing one word — or an update
    /// changing how text is divided — orphaned the entire preparation.
    /// Correctness now comes from matching each clip's own text.
    /// The library's per-document line: how much is prepared, in which
    /// voice, and how big it is — and removing it takes every voice.
    func testSummariesAndRemovalCoverEveryVoice() throws {
        let text = "First one here. Second one here."
        let units = SentenceParser.parse(text).map(\.text)
        XCTAssertEqual(units.count, 2)
        func store(_ voice: String, units: [String]) throws {
            let key = PreparedAudioStore.key(speechID: speechID, voice: voice, text: text)
            try PreparedAudioStore.prepare(key)
            var entries: [PreparedAudioStore.Manifest.Entry] = []
            for (index, unit) in units.enumerated() {
                let url = PreparedAudioStore.clipURL(for: key, text: unit)
                try Data(count: 1_000).write(to: url)
                entries.append(.init(index: index, duration: 1, words: [], text: unit, file: url.lastPathComponent))
            }
            try PreparedAudioStore.save(.init(textHash: PreparedAudioStore.hash(text), voice: voice, entries: entries), for: key)
        }
        try store("af_heart", units: [units[0]])
        try store("bm_george", units: units)

        let summaries = PreparedAudioStore.summaries(speechID: speechID, text: text, preferredVoice: "af_heart")
        XCTAssertEqual(summaries.map(\.voice), ["bm_george", "af_heart"], "complete comes before preferred")
        XCTAssertTrue(summaries[0].isComplete)
        XCTAssertEqual(summaries[0].voiceName, "George")
        XCTAssertEqual(summaries[1].done, 1)
        XCTAssertGreaterThanOrEqual(summaries[0].bytes, 2_000)

        XCTAssertTrue(PreparedAudioStore.summaries(speechID: UUID(), text: text).isEmpty)

        PreparedAudioStore.removeAll(for: speechID)
        XCTAssertTrue(PreparedAudioStore.summaries(speechID: speechID, text: text).isEmpty)
        XCTAssertNil(PreparedAudioStore.preparedVoices()[speechID])
    }

    func testKeyDoesNotDependOnTheText() {
        let a = PreparedAudioStore.key(speechID: speechID, voice: "af_heart", text: "One.")
        let b = PreparedAudioStore.key(speechID: speechID, voice: "af_heart", text: "Two.")
        XCTAssertEqual(a, b)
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
            entries: [.init(index: 0, duration: 1, words: [], text: "Hi.", file: "missing.wav")]
        )
        try PreparedAudioStore.save(manifest, for: key)
        XCTAssertNil(PreparedAudioStore.clip(for: key, text: "Hi.", index: 0))
    }

    // MARK: Addressed by text

    private func writeClip(_ key: String, text: String, index: Int) -> PreparedAudioStore.Manifest.Entry {
        let url = PreparedAudioStore.clipURL(for: key, text: text)
        FileManager.default.createFile(atPath: url.path, contents: Data("audio".utf8))
        return .init(index: index, duration: 2, words: [], text: text, file: url.lastPathComponent)
    }

    /// A change to how the document is divided moves units to new positions.
    /// Their audio must still be found.
    func testAUnitIsFoundWhereverItNowSits() throws {
        let key = PreparedAudioStore.key(speechID: speechID, voice: "af_heart")
        try PreparedAudioStore.prepare(key)
        let entries = [writeClip(key, text: "Alpha.", index: 0), writeClip(key, text: "Beta.", index: 1)]
        try PreparedAudioStore.save(.init(textHash: "h", voice: "af_heart", entries: entries), for: key)

        let clip = try XCTUnwrap(PreparedAudioStore.clip(for: key, text: "Beta.", index: 7))
        XCTAssertEqual(clip.sentenceIndex, 7, "reported at its position NOW")
    }

    /// An edited unit is re-rendered; everything else survives the edit.
    func testOnlyTheEditedUnitIsLost() throws {
        let key = PreparedAudioStore.key(speechID: speechID, voice: "af_heart")
        try PreparedAudioStore.prepare(key)
        let entries = [writeClip(key, text: "Alpha.", index: 0), writeClip(key, text: "Beta.", index: 1)]
        try PreparedAudioStore.save(.init(textHash: "h", voice: "af_heart", entries: entries), for: key)

        let now = ["Alpha.", "Beta, edited."]
        XCTAssertNotNil(PreparedAudioStore.clip(for: key, text: now[0], index: 0))
        XCTAssertNil(PreparedAudioStore.clip(for: key, text: now[1], index: 1))
        XCTAssertEqual(PreparedAudioStore.preparedCount(for: key, units: now), 1)
    }

    // MARK: Migration from the position-addressed layout

    /// Lay down a preparation the way the old layout did: `<key>-<hash>[-sN]`,
    /// clips named by index, no text in the manifest.
    private func writeLegacy(text: String, units: [String], suffix: String) throws -> URL {
        let key = PreparedAudioStore.key(speechID: speechID, voice: "af_heart")
        let name = "\(key)-\(PreparedAudioStore.hash(text))\(suffix)"
        let dir = PreparedAudioStore.root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var entries: [PreparedAudioStore.Manifest.Entry] = []
        for index in units.indices {
            FileManager.default.createFile(
                atPath: dir.appendingPathComponent("\(index).wav").path,
                contents: Data("audio \(index)".utf8)
            )
            entries.append(.init(index: index, duration: 1, words: []))
        }
        let manifest = PreparedAudioStore.Manifest(
            textHash: PreparedAudioStore.hash(text), voice: "af_heart", entries: entries
        )
        try JSONEncoder().encode(manifest).write(to: dir.appendingPathComponent("manifest.json"))
        return dir
    }

    /// The first layout had no length bound at all. A long unpunctuated block
    /// was one unit then and several now; the prose around it is unchanged,
    /// and must come across.
    func testFirstLayoutPreparationIsCarriedForward() throws {
        let block = (0..<30).map { "LINE \($0) WITH NO PUNCTUATION" }.joined(separator: "\n")
        let text = "First sentence. Second sentence.\n\n" + block
        let oldUnits = SentenceParser.parse(text, boundingSpokenLength: false).map(\.text)
        let legacy = try writeLegacy(text: text, units: oldUnits, suffix: "")

        let key = PreparedAudioStore.key(speechID: speechID, voice: "af_heart", text: text)
        let now = SentenceParser.parse(text).map(\.text)

        XCTAssertGreaterThan(now.count, oldUnits.count, "precondition: splitting did change")
        XCTAssertNotNil(PreparedAudioStore.clip(for: key, text: "First sentence.", index: 0))
        XCTAssertNotNil(PreparedAudioStore.clip(for: key, text: "Second sentence.", index: 1))
        XCTAssertEqual(
            PreparedAudioStore.preparedCount(for: key, units: now), 2,
            "only the re-split block needs rendering again"
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path), "migrated, then removed")
    }

    /// The generation that introduced today's splitting maps one to one.
    func testThirdGenerationPreparationIsCarriedForwardWhole() throws {
        let text = "One. Two. Three."
        let units = SentenceParser.parse(text).map(\.text)
        _ = try writeLegacy(text: text, units: units, suffix: "-s3")

        let key = PreparedAudioStore.key(speechID: speechID, voice: "af_heart", text: text)
        XCTAssertEqual(PreparedAudioStore.preparedCount(for: key, units: units), units.count)
    }

    /// Text recovered by re-splitting is only trustworthy for the SAME text.
    /// An edited document's old preparation is left alone, not guessed at.
    func testLegacyPreparationForEditedTextIsLeftAlone() throws {
        let original = "One. Two. Three."
        let legacy = try writeLegacy(
            text: original, units: SentenceParser.parse(original).map(\.text), suffix: "-s3"
        )
        let edited = "One. Two, changed. Three."
        let key = PreparedAudioStore.key(speechID: speechID, voice: "af_heart", text: edited)

        XCTAssertEqual(
            PreparedAudioStore.preparedCount(for: key, units: SentenceParser.parse(edited).map(\.text)), 0
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacy.path), "not ours to delete")
    }

    /// The 280-character generation never shipped and can't be reproduced.
    func testUnreproducibleGenerationIsLeftAlone() throws {
        let text = "One. Two."
        let legacy = try writeLegacy(
            text: text, units: SentenceParser.parse(text).map(\.text), suffix: "-s2"
        )
        let key = PreparedAudioStore.key(speechID: speechID, voice: "af_heart", text: text)
        XCTAssertEqual(PreparedAudioStore.preparedCount(for: key, units: ["One.", "Two."]), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacy.path))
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

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("prep-buffer-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        PreparedAudioStore.removeAll()
        try? FileManager.default.removeItem(at: directory)
    }

    /// Write real clip files so the store offers them.
    private func makePrepared(voice: String, text: String) throws -> String {
        let key = PreparedAudioStore.key(speechID: speechID, voice: voice, text: text)
        try PreparedAudioStore.prepare(key)
        var entries: [PreparedAudioStore.Manifest.Entry] = []
        for (index, sentence) in sentences.enumerated() {
            let url = PreparedAudioStore.clipURL(for: key, text: sentence)
            FileManager.default.createFile(atPath: url.path, contents: Data("audio".utf8))
            entries.append(.init(
                index: index, duration: 2, words: [], text: sentence, file: url.lastPathComponent
            ))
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

    /// Edited text re-renders rather than serving the old audio — now decided
    /// per unit, by text, under the same key.
    func testEditedTextIsRenderedNotServedStale() throws {
        let key = try makePrepared(voice: "af_heart", text: sentences.joined(separator: " "))
        let engine = CountingEngine()
        let buffer = RenderAheadBuffer(
            engine: engine, directory: directory,
            configuration: .init(lookaheadSeconds: 10, maxClipsAhead: 5, retainBehind: 1),
            scheduler: ImmediateRenderScheduler()
        )

        buffer.begin(.init(
            speechID: speechID, sentences: ["One, rewritten.", "Two.", "Three."],
            voice: "af_heart", rate: 1, preparedKey: key
        ))

        XCTAssertEqual(engine.renderCount, 1, "only the rewritten unit should render")
    }
}

/// Lock-screen chapter skips in the background: prepared audio has to play
/// no matter what the renderer is doing.
@MainActor
final class PreparedAudioWhileRenderingTests: XCTestCase {

    private final class HeldEngine: SpeechEngine {
        let identifier = "held"
        let requiresPrerendering = true
        var canRenderNow = true
        func render(sentence: String, voice: String, rate: Float, to url: URL) throws -> RenderedClip {
            FileManager.default.createFile(atPath: url.path, contents: Data("x".utf8))
            return RenderedClip(sentenceIndex: 0, url: url, duration: 1, words: [])
        }
    }

    private let speechID = UUID()
    private let units = ["Chapter one.", "Unprepared passage.", "Chapter two."]
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("prep-render-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        PreparedAudioStore.removeAll()
        try? FileManager.default.removeItem(at: directory)
    }

    /// Prepare every unit except index 1.
    private func prepareAllButOne() throws -> String {
        let key = PreparedAudioStore.key(speechID: speechID, voice: "af_heart")
        try PreparedAudioStore.prepare(key)
        var entries: [PreparedAudioStore.Manifest.Entry] = []
        for (index, unit) in units.enumerated() where index != 1 {
            let url = PreparedAudioStore.clipURL(for: key, text: unit)
            FileManager.default.createFile(atPath: url.path, contents: Data("a".utf8))
            entries.append(.init(index: index, duration: 1, words: [], text: unit, file: url.lastPathComponent))
        }
        try PreparedAudioStore.save(.init(textHash: "h", voice: "af_heart", entries: entries), for: key)
        return key
    }

    /// The device bug. A render is in flight (never finishing, as in the
    /// background) and the reader jumps to a PREPARED passage: its audio must
    /// be available at once, not after the render.
    func testPreparedAudioIsServedWhileARenderIsInFlight() throws {
        let key = try prepareAllButOne()
        let scheduler = ManualRenderScheduler()
        let buffer = RenderAheadBuffer(
            engine: HeldEngine(), directory: directory,
            configuration: .init(lookaheadSeconds: 10, maxClipsAhead: 5, retainBehind: 1),
            scheduler: scheduler
        )
        defer { buffer.stop() }
        let request = RenderAheadBuffer.Request(
            speechID: speechID, sentences: units, voice: "af_heart", rate: 1, preparedKey: key
        )

        buffer.begin(request, startingAt: 1)          // unprepared: a render goes in flight
        XCTAssertEqual(scheduler.pendingCount, 1)

        buffer.begin(request, startingAt: 2)          // the chapter skip, render still held
        XCTAssertNotNil(buffer.clip(at: 2), "prepared audio was held hostage by the render")
    }

    /// Only a prepared PLAYHEAD counts as progress. Any preparation at all used
    /// to, so an unprepared jump in the background never reported running out.
    func testUnpreparedPlayheadCannotProgressWithoutRendering() throws {
        let key = try prepareAllButOne()
        let engine = HeldEngine()
        engine.canRenderNow = false
        let buffer = RenderAheadBuffer(
            engine: engine, directory: directory,
            configuration: .init(lookaheadSeconds: 10, maxClipsAhead: 5, retainBehind: 1),
            scheduler: ImmediateRenderScheduler()
        )
        defer { buffer.stop() }
        buffer.begin(.init(
            speechID: speechID, sentences: units, voice: "af_heart", rate: 1, preparedKey: key
        ), startingAt: 1)

        XCTAssertNil(buffer.clip(at: 1))
        XCTAssertFalse(buffer.canMakeProgress, "should report running out, not wait forever")
    }

    /// The deletion bug. Playing a prepared document past its first passages
    /// must leave every prepared file in place — they belong to the
    /// preparation, not the buffer.
    func testPlayingThroughAPreparedDocumentKeepsItsFiles() throws {
        let key = PreparedAudioStore.key(speechID: speechID, voice: "af_heart")
        try PreparedAudioStore.prepare(key)
        let many = (0..<8).map { "Passage number \($0)." }
        var entries: [PreparedAudioStore.Manifest.Entry] = []
        for (index, unit) in many.enumerated() {
            let url = PreparedAudioStore.clipURL(for: key, text: unit)
            FileManager.default.createFile(atPath: url.path, contents: Data("a".utf8))
            entries.append(.init(index: index, duration: 1, words: [], text: unit, file: url.lastPathComponent))
        }
        try PreparedAudioStore.save(.init(textHash: "h", voice: "af_heart", entries: entries), for: key)

        let buffer = RenderAheadBuffer(
            engine: HeldEngine(), directory: directory,
            configuration: .init(lookaheadSeconds: 3, maxClipsAhead: 3, retainBehind: 1),
            scheduler: ImmediateRenderScheduler()
        )
        defer { buffer.stop() }
        buffer.begin(.init(
            speechID: speechID, sentences: many, voice: "af_heart", rate: 1, preparedKey: key
        ))
        for index in 1..<many.count { buffer.advance(to: index) }

        for unit in many {
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: PreparedAudioStore.clipURL(for: key, text: unit).path),
                "playback deleted the prepared audio for \(unit)"
            )
        }
        XCTAssertNotNil(PreparedAudioStore.clip(for: key, text: many[0], index: 0), "a skip back must still find it")
    }

    /// A manifest entry whose file is gone is not prepared — for the skip
    /// guard, for "Ready", and for preparing again.
    func testAnEntryWithoutItsFileDoesNotCountAsPrepared() throws {
        let key = try prepareAllButOne()
        try FileManager.default.removeItem(at: PreparedAudioStore.clipURL(for: key, text: units[0]))

        XCTAssertFalse(PreparedAudioStore.hasClip(for: key, text: units[0]))
        XCTAssertEqual(PreparedAudioStore.preparedCount(for: key, units: units), 1)
    }

    // MARK: Self-healing

    /// A passage the reader renders for a PREPARED document joins the
    /// preparation, so a lost file is restored just by listening.
    func testRenderedPassageIsAdoptedIntoAnExistingPreparation() throws {
        let key = try prepareAllButOne()                  // unit 1 missing
        let buffer = RenderAheadBuffer(
            engine: HeldEngine(), directory: directory,
            configuration: .init(lookaheadSeconds: 10, maxClipsAhead: 5, retainBehind: 1),
            scheduler: ImmediateRenderScheduler()
        )
        defer { buffer.stop() }
        buffer.begin(.init(
            speechID: speechID, sentences: units, voice: "af_heart", rate: 1, preparedKey: key
        ), startingAt: 1)

        XCTAssertTrue(PreparedAudioStore.hasClip(for: key, text: units[1]), "the rendered passage was not kept")
        XCTAssertEqual(PreparedAudioStore.preparedCount(for: key, units: units), units.count)
    }

    /// Starting a document clears the last one's clips in the background. That
    /// cleanup must never take a clip rendered for the new document.
    func testClearingTheLastDocumentKeepsTheNewDocumentsClips() throws {
        for round in 0..<50 {
            let buffer = RenderAheadBuffer(
                engine: HeldEngine(), directory: directory,
                configuration: .init(lookaheadSeconds: 10, maxClipsAhead: 5, retainBehind: 1),
                scheduler: ImmediateRenderScheduler()
            )
            let request = RenderAheadBuffer.Request(
                speechID: speechID, sentences: units, voice: "af_heart", rate: 1
            )
            buffer.begin(request)
            buffer.begin(request)
            Thread.sleep(forTimeInterval: 0.01)      // the cleanups get their chance

            let clip = try XCTUnwrap(buffer.clip(at: 0))
            XCTAssertTrue(FileManager.default.fileExists(atPath: clip.url.path), "round \(round) lost its first clip")
            let left = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            XCTAssertLessThanOrEqual(left.filter { !$0.hasPrefix("old-") }.count, units.count)
        }
    }

    /// Listening is not an opt-in to storage.
    func testUnpreparedDocumentsGainNoPreparationFromListening() {
        let key = PreparedAudioStore.key(speechID: speechID, voice: "af_heart")
        let buffer = RenderAheadBuffer(
            engine: HeldEngine(), directory: directory,
            configuration: .init(lookaheadSeconds: 10, maxClipsAhead: 5, retainBehind: 1),
            scheduler: ImmediateRenderScheduler()
        )
        defer { buffer.stop() }
        buffer.begin(.init(
            speechID: speechID, sentences: units, voice: "af_heart", rate: 1, preparedKey: key
        ))

        XCTAssertNil(PreparedAudioStore.manifest(for: key))
        XCTAssertFalse(FileManager.default.fileExists(atPath: PreparedAudioStore.directory(for: key).path))
    }

    /// A save from a writer that doesn't know about an entry must not erase it.
    func testSavingKeepsEntriesAnotherWriterAdded() throws {
        let key = try prepareAllButOne()
        let url = PreparedAudioStore.clipURL(for: key, text: units[1])
        FileManager.default.createFile(atPath: url.path, contents: Data("a".utf8))
        try PreparedAudioStore.save(.init(textHash: "h", voice: "af_heart", entries: [
            .init(index: 1, duration: 1, words: [], text: units[1], file: url.lastPathComponent)
        ]), for: key)

        XCTAssertEqual(PreparedAudioStore.preparedCount(for: key, units: units), units.count)
    }

    // MARK: Skip targets

    /// The device case: four "chapters" in a title block, then none.
    private let titleBlockChapters = [0, 24, 44, 69]
    private let passages = [0, 69, 117, 160, 200]

    func testNextFallsBackToThePassageWhenChaptersRunOut() {
        let target = SpeakEasy.skipTarget(
            forward: true, position: 80, chapters: titleBlockChapters, passages: passages,
            playable: { _ in true }
        )
        XCTAssertEqual(target, 117)
    }

    func testNextSkipsAnUnplayableChapterForThePassage() {
        let target = SpeakEasy.skipTarget(
            forward: true, position: 10, chapters: [150], passages: passages,
            playable: { $0 != 150 }
        )
        XCTAssertEqual(target, 69)
    }

    func testPreviousRestartsTheChapterWhenWellIntoIt() {
        let target = SpeakEasy.skipTarget(
            forward: false, position: 110, chapters: titleBlockChapters, passages: passages,
            playable: { _ in true }
        )
        XCTAssertEqual(target, 69)
    }

    func testPreviousFallsBackToThePassageWhenTheChapterIsUnplayable() {
        // At 170 the chapter to restart (30) is in an unplayable passage, so the
        // passage rule applies: 170 is only just into passage 160, so it goes
        // to the passage before.
        let target = SpeakEasy.skipTarget(
            forward: false, position: 170, chapters: [0, 30], passages: passages,
            playable: { $0 >= 69 }
        )
        XCTAssertEqual(target, 117)
    }

    /// With no chapters at all the buttons still move by passage.
    func testNoChaptersMovesByPassage() {
        XCTAssertEqual(SpeakEasy.skipTarget(
            forward: true, position: 70, chapters: [], passages: passages, playable: { _ in true }
        ), 117)
        XCTAssertEqual(SpeakEasy.skipTarget(
            forward: false, position: 118, chapters: [], passages: passages, playable: { _ in true }
        ), 69)
    }

    func testNothingPlayableMeansNoSkip() {
        XCTAssertNil(SpeakEasy.skipTarget(
            forward: false, position: 69, chapters: titleBlockChapters, passages: passages,
            playable: { $0 >= 69 && $0 != 69 }
        ))
    }

    /// Starting mid-passage keeps the read head where it was put.
    func testEnteringAUnitKeepsAPositionInsideIt() {
        let unit = NSRange(location: 100, length: 50)
        XCTAssertEqual(SpeakEasy.position(enteringUnit: unit, from: 120), 120)
        XCTAssertEqual(SpeakEasy.position(enteringUnit: unit, from: 100), 100)
        XCTAssertEqual(SpeakEasy.position(enteringUnit: unit, from: 90), 100, "from before: its start")
        XCTAssertEqual(SpeakEasy.position(enteringUnit: unit, from: 150), 100, "from after: its start")
    }

    /// And so repeated "next" walks forward through chapters that start
    /// mid-passage, instead of finding the same one again.
    func testRepeatedNextAdvancesThroughMidPassageChapters() {
        let unit = NSRange(location: 100, length: 50)
        let chapters = [120, 140, 400]
        var position = 0
        var visited: [Int] = []
        for _ in 0..<3 {
            guard let next = SpeakEasy.nextChapterStart(after: position, in: chapters) else { break }
            visited.append(next)
            position = next <= 150 ? SpeakEasy.position(enteringUnit: unit, from: next) : next
        }
        XCTAssertEqual(visited, [120, 140, 400])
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

/// Seeking during Studio playback — what tap-to-jump in the page reader does.
/// It was unreliable in three different ways, and the root of it was `stop()`
/// leaving the transport state untouched on the clip path.
@MainActor
final class StudioSeekTests: XCTestCase {

    /// The bug behind "stuck in reading but never reads": stopping clip
    /// playback cleared isUsingClips but left isSpeaking true, so the app
    /// reported that it was reading while nothing played — and
    /// startClipPlayback then skipped reseating the sentence index, because it
    /// only does that when it believes it is not already speaking.
    func testStoppingClipPlaybackClearsTheTransport() {
        let spek = SpeakEasy()
        spek.speech = "One. Two. Three. Four."
        spek.setup()
        spek.setClipStateForTesting(usingClips: true, speaking: true)
        spek.stop()
        XCTAssertFalse(spek.isSpeaking, "the app would still claim to be reading")
        XCTAssertFalse(spek.isPaused)
        XCTAssertNil(spek.currentWordInSentence, "a stale highlight would be left behind")
    }

    /// A seek while stopped moves the read head and the sentence index without
    /// starting anything.
    func testSeekWhileStoppedJustMoves() throws {
        let spek = SpeakEasy()
        spek.speech = "One. Two. Three. Four."
        spek.setup()
        let target = (spek.speech as NSString).range(of: "Three").location
        spek.setPlaybackPosition(character: target, voice: "Samantha")
        XCTAssertEqual(spek.playbackPosition, target)
        XCTAssertEqual(spek.currentSentenceIndex, spek.findSentenceIndex(for: target))
        XCTAssertFalse(spek.isSpeaking)
    }

    /// Out-of-range taps must not escape the document — a tap can arrive with
    /// any offset the page reader computed.
    func testSeekClampsToTheDocument() {
        let spek = SpeakEasy()
        spek.speech = "One. Two."
        spek.setup()
        spek.setPlaybackPosition(character: -500, voice: "Samantha")
        XCTAssertEqual(spek.playbackPosition, 0)
        spek.setPlaybackPosition(character: 10_000, voice: "Samantha")
        XCTAssertEqual(spek.playbackPosition, spek.totalCharacters)
        XCTAssertGreaterThanOrEqual(spek.sliderPosition, 0)
        XCTAssertLessThanOrEqual(spek.sliderPosition, 1)
    }
}
