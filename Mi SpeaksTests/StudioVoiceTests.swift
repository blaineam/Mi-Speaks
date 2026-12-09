//
//  StudioVoiceTests.swift
//  Mi SpeaksTests
//
//  The Studio Voices catalog, the install store, and the two pure functions
//  the word highlight depends on: token chunking and duration attribution.
//

import XCTest
import Misaki
@testable import Mi_Speaks

@MainActor
final class StudioVoiceCatalogTests: XCTestCase {

    func testCatalogIsTheTwentyEightEnglishVoices() {
        // Kokoro ships 54 voices across 8 languages, but the bundled G2P is
        // English-only, so offering the rest would produce silence.
        XCTAssertEqual(StudioVoice.all.count, 28)
        XCTAssertTrue(
            StudioVoice.all.allSatisfy { $0.id.hasPrefix("a") || $0.id.hasPrefix("b") },
            "only American (a*) and British (b*) voices are usable"
        )
    }

    func testVoiceIdsAreUnique() {
        XCTAssertEqual(Set(StudioVoice.all.map(\.id)).count, StudioVoice.all.count)
    }

    func testDefaultVoiceIsInTheCatalog() {
        XCTAssertNotNil(StudioVoice.voice(id: StudioVoice.default))
    }

    func testCatalogCoversBothAccentsAndGenders() {
        for accent in StudioVoice.Accent.allCases {
            for female in [true, false] {
                XCTAssertTrue(
                    StudioVoice.all.contains { $0.accent == accent && $0.isFemale == female },
                    "missing \(accent) \(female ? "female" : "male")"
                )
            }
        }
    }

    // MARK: - Routing

    func testStudioAndSystemVoicesAreDistinguishable() {
        // System voices are identified by display name, Studio voices by
        // Kokoro id — the picker has to route a selection to the right engine.
        XCTAssertTrue(StudioVoice.isStudioVoice("af_heart"))
        XCTAssertFalse(StudioVoice.isStudioVoice("Samantha"))
        XCTAssertFalse(StudioVoice.isStudioVoice(""))
    }

    func testBlendsAreRecognisedAsStudioVoices() {
        XCTAssertTrue(StudioVoice.isStudioVoice("af_heart,am_michael"))
        XCTAssertEqual(StudioVoice.components(of: "af_heart,am_michael").count, 2)
    }

    func testABlendWithAnUnknownComponentIsNotAStudioVoice() {
        // Voice ids arrive from outside the app (an Ari job file) and each
        // blend component becomes a file name under the voices folder.
        XCTAssertFalse(StudioVoice.isStudioVoice("af_heart,../../../tmp/evil"))
        XCTAssertFalse(StudioVoice.isStudioVoice("../x,af_heart"))
        XCTAssertFalse(StudioVoice.isStudioVoice("af_heart,"))
        XCTAssertFalse(StudioVoice.isStudioVoice(","))
        XCTAssertFalse(StudioVoiceStore.isVoiceInstalled("af_heart,../../../tmp/evil"))
        XCTAssertFalse(StudioVoiceSettings.canUse(voice: "af_heart,../../x", hasPremium: true))
        XCTAssertTrue(StudioVoice.isStudioVoice("af_heart, am_michael,bf_emma"))
    }

    func testBlendTakesItsAccentFromTheFirstComponent() {
        // The accent decides which lexicon phonemizes the text, so it cannot
        // be ambiguous.
        XCTAssertEqual(StudioVoice.accent(of: "bf_emma,af_heart"), .british)
        XCTAssertEqual(StudioVoice.accent(of: "af_heart,bf_emma"), .american)
        XCTAssertEqual(StudioVoice.accent(of: "nonsense"), .american, "falls back rather than crashing")
    }

    func testBlendComponentsIgnoreWhitespace() {
        XCTAssertEqual(StudioVoice.components(of: " af_heart , am_michael ").count, 2)
    }
}

@MainActor
final class StudioVoiceStoreTests: XCTestCase {

    func testModelCountsAsAbsentWhenNothingIsInstalled() {
        // The suite runs without the 310MB download, which is exactly the
        // state a fresh install is in.
        if !FileManager.default.fileExists(atPath: StudioVoiceStore.configURL.path) {
            XCTAssertFalse(StudioVoiceStore.isModelInstalled)
        }
    }

    func testPaths() {
        XCTAssertEqual(StudioVoiceStore.weightsURL.lastPathComponent, "kokoro-v1_0.safetensors")
        XCTAssertEqual(StudioVoiceStore.voiceURL(for: "af_heart").lastPathComponent, "af_heart.npy")
        XCTAssertTrue(
            StudioVoiceStore.root.path.contains("Application Support"),
            "a 310MB download the user waited for must not live in Caches, where the system can evict it"
        )
    }
}

@MainActor
final class ForegroundStateTests: XCTestCase {

    func testStartsInactiveUntilToldOtherwise() {
        XCTAssertFalse(ForegroundState(initiallyActive: false).isActive)
    }

    func testReportsChangesOnlyWhenTheValueActuallyChanges() {
        let state = ForegroundState(initiallyActive: false)
        var changes: [Bool] = []
        state.onChange = { changes.append($0) }

        state.set(active: true)
        state.set(active: true)   // no change — must not fire again
        state.set(active: false)

        XCTAssertEqual(changes, [true, false])
    }
}

@MainActor
final class KokoroEngineTests: XCTestCase {

    private func token(_ text: String, phonemes: String?, whitespace: String = " ") -> MToken {
        MToken(text: text, tag: "NN", whitespace: whitespace, phonemes: phonemes)
    }

    // MARK: - Permission

    func testCannotRenderWhileBackgrounded() {
        let state = ForegroundState(initiallyActive: false)
        let engine = KokoroSpeechEngine(foreground: state)
        XCTAssertFalse(
            engine.canRenderNow,
            "submitting Metal work from the background does not fail politely, it kills the app"
        )
    }

    /// Constructing the engine must not touch MLX. It used to set the GPU
    /// cache limit in `init`, which reaches into MLX's Metal allocator and
    /// `abort()`s in the simulator — taking this whole suite, and the store
    /// screenshot rigs, down with it.
    func testConstructingTheEngineDoesNotTouchMLX() {
        _ = KokoroSpeechEngine(foreground: ForegroundState(initiallyActive: true))
        _ = KokoroSpeechEngine(foreground: ForegroundState(initiallyActive: false))
        // Reaching this line without aborting IS the assertion.
        XCTAssertTrue(true)
    }

    func testEngineReportsItselfUnavailableInTheSimulator() {
        #if targetEnvironment(simulator)
        XCTAssertFalse(KokoroSpeechEngine.isSupported)
        XCTAssertFalse(
            KokoroSpeechEngine(foreground: ForegroundState(initiallyActive: true)).canRenderNow,
            "the simulator has no Metal device MLX can use"
        )
        #else
        XCTAssertTrue(KokoroSpeechEngine.isSupported)
        #endif
    }

    func testRequiresPrerenderingBecauseItCannotRunInTheBackground() {
        XCTAssertTrue(KokoroSpeechEngine(foreground: ForegroundState()).requiresPrerendering)
    }

    func testRenderRefusesWithoutTheModelInstalled() {
        let state = ForegroundState(initiallyActive: true)
        let engine = KokoroSpeechEngine(foreground: state)
        guard !StudioVoiceStore.isModelInstalled else {
            return   // a dev machine with the model present
        }
        XCTAssertThrowsError(
            try engine.render(
                sentence: "Hello.", voice: "af_heart", rate: 1,
                to: FileManager.default.temporaryDirectory.appendingPathComponent("x.wav")
            )
        )
    }

    func testEmptyTextIsRejectedFirst() {
        let engine = KokoroSpeechEngine(foreground: ForegroundState(initiallyActive: true))
        XCTAssertThrowsError(
            try engine.render(
                sentence: "  ", voice: "af_heart", rate: 1,
                to: FileManager.default.temporaryDirectory.appendingPathComponent("y.wav")
            )
        ) { error in
            XCTAssertEqual(error as? SpeechEngineError, .emptyText)
        }
    }

    // MARK: - Chunking

    func testChunkingNeverSplitsAWord() {
        // A word split across two forward passes yields two partial timings
        // and an audible seam mid-word.
        let tokens = (0..<20).map { token("word\($0)", phonemes: "wˈɜɹd") }
        let chunks = KokoroSpeechEngine.chunk(tokens, limit: 20)
        XCTAssertGreaterThan(chunks.count, 1, "the limit should force several chunks")
        XCTAssertEqual(chunks.flatMap { $0 }.count, tokens.count, "no token may be lost")
        for chunk in chunks {
            let length = chunk.reduce(0) { $0 + (($1.phonemes ?? "") + $1.whitespace).count }
            // A single token longer than the limit has to go somewhere, so the
            // guarantee is "never split", not "never exceed".
            XCTAssertTrue(length <= 20 || chunk.count == 1, "chunk was \(length)")
        }
    }

    func testChunkingKeepsEverythingInOneChunkWhenItFits() {
        let tokens = [token("Hello", phonemes: "hɛlˈO"), token("there", phonemes: "ðɛɹ")]
        XCTAssertEqual(KokoroSpeechEngine.chunk(tokens, limit: 510).count, 1)
    }

    func testChunkingEmptyInput() {
        XCTAssertTrue(KokoroSpeechEngine.chunk([], limit: 510).isEmpty)
    }

    // MARK: - Duration attribution

    /// Exercises the mapping that makes the highlight frame-accurate:
    /// `KModel.tokenize` is `[0] + phonemes.compactMap { vocab[$0] } + [0]`,
    /// one slot per in-vocabulary phoneme CHARACTER.
    func testDurationsAreAttributedToTheRightWords() {
        let sentence = "ab cd"
        let chunk = [token("ab", phonemes: "ab"), token("cd", phonemes: "cd", whitespace: "")]
        let pieces = ["ab ", "cd"]
        // vocab deliberately EXCLUDES the space, so it consumes no slot.
        let vocab = ["a": 1, "b": 2, "c": 3, "d": 4]
        // pad + a,b + c,d + pad
        let predDur = [10, 10, 10, 20, 20, 10]

        let words = KokoroSpeechEngine.timings(
            chunk: chunk, pieces: pieces, predDur: predDur, vocab: vocab,
            samplesPerFrame: 240, offset: 0, sentence: sentence
        )

        XCTAssertEqual(words.count, 2)
        // "ab" starts after the 10-frame pad and runs 20 frames.
        XCTAssertEqual(words[0].start, 10 * 240 / 24_000, accuracy: 0.0001)
        XCTAssertEqual(words[0].end, 30 * 240 / 24_000, accuracy: 0.0001)
        // "cd" follows immediately and runs 40 frames.
        XCTAssertEqual(words[1].start, 30 * 240 / 24_000, accuracy: 0.0001)
        XCTAssertEqual(words[1].end, 70 * 240 / 24_000, accuracy: 0.0001)
        XCTAssertEqual(words[0].range.location, 0)
        XCTAssertEqual(words[1].range.location, 3, "ranges point into the ORIGINAL sentence")
    }

    func testTimingsAreMonotonicAndGapFree() {
        let sentence = "one two three"
        let chunk = [
            token("one", phonemes: "wˈʌn"),
            token("two", phonemes: "tˈu"),
            token("three", phonemes: "θɹˈi", whitespace: ""),
        ]
        let pieces = chunk.map { ($0.phonemes ?? "") + $0.whitespace }
        let vocab = Dictionary(
            uniqueKeysWithValues: "wˈʌntuθɹi ".map { (String($0), 1) }
        )
        let slots = pieces.joined().count
        let predDur = [5] + Array(repeating: 6, count: slots) + [5]

        let words = KokoroSpeechEngine.timings(
            chunk: chunk, pieces: pieces, predDur: predDur, vocab: vocab,
            samplesPerFrame: 240, offset: 0, sentence: sentence
        )
        XCTAssertEqual(words.count, 3)
        // The leading pad token owns the frames before the first word, so the
        // chain starts where word 0 starts rather than at zero.
        var previousEnd = words[0].start
        for word in words {
            XCTAssertEqual(word.start, previousEnd, accuracy: 0.0001, "no gaps between words")
            XCTAssertGreaterThan(word.end, word.start)
            previousEnd = word.end
        }
    }

    func testPunctuationConsumesTimeButIsNotHighlighted() {
        let sentence = "hi"
        let chunk = [token("hi", phonemes: "hI", whitespace: ""), token(".", phonemes: ".", whitespace: "")]
        let pieces = ["hI", "."]
        let vocab = ["h": 1, "I": 2, ".": 3]
        let words = KokoroSpeechEngine.timings(
            chunk: chunk, pieces: pieces, predDur: [0, 10, 10, 5, 0], vocab: vocab,
            samplesPerFrame: 240, offset: 0, sentence: sentence
        )
        XCTAssertEqual(words.count, 1, "the period is spoken time but not a word to highlight")
        XCTAssertEqual(words[0].range.length, 2)
    }

    func testOffsetShiftsEveryTimingForLaterChunks() {
        let chunk = [token("ab", phonemes: "ab", whitespace: "")]
        let words = KokoroSpeechEngine.timings(
            chunk: chunk, pieces: ["ab"], predDur: [0, 10, 10, 0],
            vocab: ["a": 1, "b": 2], samplesPerFrame: 240, offset: 5.0, sentence: "ab"
        )
        XCTAssertEqual(words.first?.start ?? -1, 5.0, accuracy: 0.0001)
    }

    func testRepeatedWordsMapToSuccessiveOccurrences() {
        let sentence = "go go"
        let chunk = [token("go", phonemes: "ɡO"), token("go", phonemes: "ɡO", whitespace: "")]
        let pieces = ["ɡO ", "ɡO"]
        let vocab = ["ɡ": 1, "O": 2]
        let words = KokoroSpeechEngine.timings(
            chunk: chunk, pieces: pieces, predDur: [0, 5, 5, 5, 5, 0], vocab: vocab,
            samplesPerFrame: 240, offset: 0, sentence: sentence
        )
        XCTAssertEqual(words.count, 2)
        XCTAssertEqual(words[0].range.location, 0)
        XCTAssertEqual(words[1].range.location, 3, "the second 'go', not the first again")
    }
}

@MainActor
final class StudioVoiceInstallerTests: XCTestCase {

    func testProgressFractionIsZeroBeforeATotalIsKnown() {
        // HuggingFace does not always send Content-Length up front; a
        // progress bar that jumps to 100% on the first byte is worse than one
        // that waits.
        XCTAssertEqual(StudioVoiceInstaller.Phase.downloading(completed: 5, total: 0).fraction, 0)
        XCTAssertEqual(StudioVoiceInstaller.Phase.notInstalled.fraction, 0)
        XCTAssertEqual(StudioVoiceInstaller.Phase.verifying.fraction, 0)
    }

    func testProgressFraction() {
        XCTAssertEqual(
            StudioVoiceInstaller.Phase.downloading(completed: 50, total: 200).fraction,
            0.25, accuracy: 0.0001
        )
        XCTAssertEqual(StudioVoiceInstaller.Phase.installed.fraction, 1)
    }

    func testProgressNeverExceedsOne() {
        // A resumed download can report more written than the remaining
        // Content-Length implies.
        XCTAssertEqual(
            StudioVoiceInstaller.Phase.downloading(completed: 500, total: 200).fraction, 1
        )
    }

    func testEngineErrorsSurfaceTheirOwnMessage() {
        let message = StudioVoiceInstaller.describe(
            SpeechEngineError.renderFailed("weights are truncated")
        )
        XCTAssertEqual(message, "weights are truncated")
    }

    func testOtherErrorsFallBackToTheSystemDescription() {
        let message = StudioVoiceInstaller.describe(
            NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        )
        XCTAssertFalse(message.isEmpty)
    }

    @MainActor
    func testFreshInstallerReportsNotInstalled() {
        guard !StudioVoiceStore.isModelInstalled else {
            return   // a dev machine with the model already present
        }
        let installer = StudioVoiceInstaller()
        XCTAssertEqual(installer.phase, .notInstalled)
        XCTAssertFalse(installer.isBusy)
        XCTAssertTrue(installer.installedVoices.isEmpty)
    }
}

/// The crash that came out of real use: Prepare Full Document and the reader's
/// render-ahead buffer each held their own engine, so two MLX forward passes
/// could be in flight at once. Each peaks around 1.4 GB, and iOS jetsammed the
/// app mid-preparation.
@MainActor
final class StudioEngineSharingTests: XCTestCase {

    /// One engine for the whole process. Three callers used to make three, and
    /// each one loads 310 MB of weights.
    @MainActor
    func testEveryCallerGetsTheSameEngine() {
        XCTAssertTrue(StudioEngine.shared === StudioEngine.shared)
        XCTAssertTrue(DocumentPreparer().engineForTesting === StudioEngine.shared)
        XCTAssertTrue(StudioVoicePreviewer().engineForTesting === StudioEngine.shared)
    }

    /// `make()` still hands back a fresh one, because the DEBUG lab and the
    /// tests load and unload independently of the running app.
    func testMakeStillProducesAnIndependentEngine() {
        XCTAssertFalse(StudioEngine.make() === StudioEngine.shared)
    }

    /// Renders must not overlap. Two callers hammering one engine should come
    /// out serialised rather than concurrent — proved with a counter that
    /// records the high-water mark of simultaneous renders.
    func testRendersAreSerialised() {
        let engine = CountingEngine()
        // This test exists to drive ONE engine from eight queues at once, so
        // the crossing is deliberate — box it rather than weaken the type.
        let box = EngineBox(engine)
        let group = DispatchGroup()
        for _ in 0..<8 {
            DispatchQueue.global().async(group: group) {
                _ = try? box.engine.render(
                    sentence: "Hello.", voice: "af_heart", rate: 1,
                    to: FileManager.default.temporaryDirectory
                        .appendingPathComponent("serialise-\(UUID().uuidString).wav")
                )
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 20), .success)
        XCTAssertEqual(engine.peakConcurrent, 1, "two renders at once is what jetsammed the app")
        XCTAssertEqual(engine.completed, 8)
    }
}

/// Stands in for the real engine's serialisation contract: it records how many
/// renders were ever in flight together.
private final class CountingEngine: SpeechEngine {
    let identifier = "counting"
    let requiresPrerendering = true
    var canRenderNow: Bool { true }

    private let renderLock = NSLock()
    private let counterLock = NSLock()
    private var inFlight = 0
    private(set) var peakConcurrent = 0
    private(set) var completed = 0

    func render(sentence: String, voice: String, rate: Float, to url: URL) throws -> RenderedClip {
        renderLock.lock(); defer { renderLock.unlock() }
        counterLock.lock(); inFlight += 1; peakConcurrent = max(peakConcurrent, inFlight); counterLock.unlock()
        Thread.sleep(forTimeInterval: 0.05)
        counterLock.lock(); inFlight -= 1; completed += 1; counterLock.unlock()
        return RenderedClip(sentenceIndex: 0, url: url, duration: 1, words: [])
    }
}

/// A device turned up with 7 of 28 voice packs: the one-shot install had been
/// interrupted and nothing ever went back for the rest. The user experienced
/// that as most of the Studio voices simply having no sound — a preview button
/// that did nothing, and a selected voice that silently read in a system voice
/// instead.
@MainActor
final class PartialVoiceInstallTests: XCTestCase {

    @MainActor
    func testMissingVoicesAreEveryCatalogVoiceNotOnDisk() {
        let installer = StudioVoiceInstaller()
        let missing = Set(installer.missingVoices)
        let installed = installer.installedVoices
        // The two sets partition the catalog: nothing counted twice, nothing lost.
        XCTAssertEqual(missing.count + installed.count, StudioVoice.all.count)
        XCTAssertTrue(missing.isDisjoint(with: installed))
        for id in missing {
            XCTAssertFalse(StudioVoiceStore.isVoiceInstalled(id), "\(id) is on disk but reported missing")
        }
    }

    /// The catalog is what the picker renders, so a voice missing from it can
    /// never be recovered by "Get the rest".
    @MainActor
    func testEveryCatalogVoiceIsAccountedFor() {
        let installer = StudioVoiceInstaller()
        let known = Set(StudioVoice.all.map(\.id))
        XCTAssertTrue(Set(installer.missingVoices).isSubset(of: known))
    }
}
