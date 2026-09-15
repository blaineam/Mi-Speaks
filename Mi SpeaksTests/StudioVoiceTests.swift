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
