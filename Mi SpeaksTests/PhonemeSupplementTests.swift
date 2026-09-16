//
//  PhonemeSupplementTests.swift
//  Mi SpeaksTests
//
//  The supplement exists because Kokoro's bundled G2P DELETES words it does
//  not know rather than mispronouncing them, so these tests care about two
//  things: that the real names come back, and that the derivation layers never
//  make a word worse than leaving it alone.
//

import XCTest
@testable import Mi_Speaks

@MainActor
final class PhonemeSupplementTests: XCTestCase {

    private var supplement: PhonemeSupplement!

    override func setUp() async throws {
        // Bundle.main under XCTest is the test host (the app), which is where
        // the resource is copied.
        supplement = PhonemeSupplement()
        // Deliberately NOT XCTSkipIf: skipping on a missing resource is the
        // same silent degradation this file exists to catch, and it turns a
        // packaging regression into a green run with a skip nobody reads.
        XCTAssertNil(
            supplement.loadFailure,
            "the bundled dictionary did not load: \(supplement.loadFailure?.description ?? "")"
        )
    }

    // MARK: - Loading loudly

    /// The bug this guards: the loader used to fall back to an empty dictionary
    /// in silence, which is indistinguishable at every call site from "that
    /// word isn't covered" — so a packaging mistake surfaced to the reader as
    /// words vanishing from a book, with nothing anywhere saying why.
    func testMissingResourceIsReportedRatherThanSilent() throws {
        PhonemeSupplement.trapsOnLoadFailure = false
        defer { PhonemeSupplement.trapsOnLoadFailure = true }

        let empty = PhonemeSupplement(bundle: .init(), resource: "does-not-exist")
        XCTAssertEqual(empty.count, 0)
        XCTAssertEqual(empty.loadFailure, .missingResource("does-not-exist"))
        XCTAssertTrue(
            empty.loadFailure?.description.contains("not in the bundle") == true,
            "the failure has to say what went wrong: \(empty.loadFailure?.description ?? "")"
        )
    }

    func testAHealthyLoadReportsNoFailure() {
        XCTAssertNil(supplement.loadFailure)
        XCTAssertGreaterThanOrEqual(supplement.count, PhonemeSupplement.minimumEntries)
    }

    /// `prepare()` is what the app calls before speaking; it has to hand back
    /// the problem rather than swallow it.
    func testPrepareSurfacesTheFailure() {
        XCTAssertNil(PhonemeSupplement.prepare())
    }

    // MARK: - The resource itself

    func testDictionaryLoadsTheExpectedScale() {
        XCTAssertGreaterThan(
            supplement.count, 120_000,
            "the whole CMUdict (~126k) ships, not just the words Misaki lacks — the derivation layers need the common words as building blocks"
        )
    }

    func testCarriesOrdinaryWordsAsCompoundBuildingBlocks() {
        // These are words Misaki already knows, kept deliberately so
        // "Netherfield" can resolve as "nether" + "field".
        XCTAssertNotNil(supplement.pronunciation(for: "nether"))
        XCTAssertNotNil(supplement.pronunciation(for: "field"))
    }

    func testLoadsFastEnoughToNotStallAReader() {
        // One-shot parse of a 1.5 MB TSV. Generous bound — this is a
        // regression guard against someone switching to a slow format, not a
        // benchmark.
        let start = Date()
        let fresh = PhonemeSupplement()
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertGreaterThan(fresh.count, 0)
        XCTAssertLessThan(elapsed, 3.0, "parsing the supplement took \(elapsed)s")
    }

    // MARK: - The words that were actually being dropped

    func testRestoresTheNamesThatUsedToVanish() throws {
        // Every one of these was silently deleted from Pride and Prejudice:
        // Darcy 425x, Bennet 332x, Bingley 306x, Wickham 199x.
        for name in ["Darcy", "Bennet", "Bingley", "Wickham", "Catherine", "Lizzy", "Lucas"] {
            let resolved = try XCTUnwrap(
                supplement.pronunciation(for: name), "\(name) should now be pronounceable"
            )
            XCTAssertEqual(resolved.source, .dictionary)
            XCTAssertFalse(resolved.phonemes.isEmpty)
        }
    }

    func testKnownPronunciationIsExact() throws {
        // dˈɑɹsi is the value the spike synthesized and listened to.
        let darcy = try XCTUnwrap(supplement.pronunciation(for: "Darcy"))
        XCTAssertEqual(darcy.phonemes, "dˈɑɹsi")
    }

    func testEveryPhonemeStaysInsideKokorosVocabulary() throws {
        // Kokoro writes the five English diphthongs as SINGLE characters
        // (A=eɪ, I=aɪ, O=oʊ, W=aʊ, Y=ɔɪ). A textbook IPA table produces
        // characters the tokenizer silently drops, which shifts every
        // duration and therefore every word highlight.
        let vocabulary = Set("AIOWYbdfhijklmnpstuvwzæðŋɑɔəɛɜɡɪɹɾʃʊʌʒʤʧˈˌθᵊᵻʔ")
        for word in ["Darcy", "Bennet", "Bingley", "Wickham", "Elizabeth", "Gardiner"] {
            guard let resolved = supplement.pronunciation(for: word) else { continue }
            let strays = Set(resolved.phonemes).subtracting(vocabulary)
            XCTAssertTrue(strays.isEmpty, "\(word) produced out-of-vocab \(strays)")
        }
    }

    // MARK: - Casing and punctuation

    func testLookupIsCaseInsensitive() {
        let upper = supplement.pronunciation(for: "DARCY")?.phonemes
        let lower = supplement.pronunciation(for: "darcy")?.phonemes
        XCTAssertEqual(upper, lower)
        XCTAssertNotNil(upper)
    }

    func testTrailingPunctuationIsStripped() {
        // "Allen." showed up in the audit with the period attached.
        XCTAssertEqual(
            supplement.pronunciation(for: "Darcy.")?.phonemes,
            supplement.pronunciation(for: "Darcy")?.phonemes
        )
        XCTAssertEqual(PhonemeSupplement.normalize("“Darcy,”"), "darcy")
    }

    func testUnknownWordStaysUnknownRatherThanGuessing() {
        XCTAssertNil(
            supplement.pronunciation(for: "zzzqqqx", allowCompounds: false),
            "an unpronounceable string must return nil, not a fabricated pronunciation"
        )
    }

    // MARK: - Layer ordering

    func testInflectionBeatsCompoundSplitting() throws {
        // THE ordering bug: with compounds tried first, "Bennets" resolves as
        // "ben" + "nets" and "pleasanter" as "plea" + "santer".
        let bennets = try XCTUnwrap(supplement.pronunciation(for: "Bennets"))
        guard case let .inflection(stem) = bennets.source else {
            return XCTFail("Bennets resolved via \(bennets.source), expected inflection")
        }
        XCTAssertEqual(stem, "bennet")
        let bennet = try XCTUnwrap(supplement.pronunciation(for: "Bennet"))
        XCTAssertTrue(
            bennets.phonemes.hasPrefix(bennet.phonemes),
            "the plural should be the singular plus an ending"
        )
    }

    func testPluralUsesVoicingRulesRatherThanAlwaysAppendingS() throws {
        // "Bennet" ends /t/ — voiceless — so the plural is /s/, not /z/.
        let bennets = try XCTUnwrap(supplement.pronunciation(for: "Bennets"))
        XCTAssertTrue(bennets.phonemes.hasSuffix("s"))
        XCTAssertFalse(bennets.phonemes.hasSuffix("zs"))
    }

    func testCompoundSplittingIsOptional() {
        // The weakest layer must be switchable off, because it guesses.
        let withCompounds = supplement.pronunciation(for: "Netherfield", allowCompounds: true)
        let without = supplement.pronunciation(for: "Netherfield", allowCompounds: false)
        XCTAssertNotNil(withCompounds, "nether + field should resolve")
        XCTAssertNil(without, "Netherfield is in neither dictionary on its own")
    }

    func testCompoundDemotesTheSecondPrimaryStress() throws {
        // Two primary stresses in one word reads as two words being
        // announced: "lˈɔŋbˈɔɹn" instead of "lˈɔŋbˌɔɹn".
        let resolved = try XCTUnwrap(supplement.pronunciation(for: "Netherfield"))
        guard case .compound = resolved.source else {
            return XCTFail("expected a compound split, got \(resolved.source)")
        }
        XCTAssertEqual(
            resolved.phonemes.filter { $0 == "ˈ" }.count, 1,
            "a compound should keep exactly one primary stress: \(resolved.phonemes)"
        )
    }

    // MARK: - Annotation

    func testAnnotatesOnlyTheWordsTheEngineFailedOn() {
        // The caller passes the words its own G2P could not resolve. Nothing
        // else may be touched — over-annotating measurably changed the
        // pronunciation of words that were already correct.
        let text = "Mr. Darcy walked home."
        let annotated = supplement.annotate(text, unresolved: ["Darcy"])
        XCTAssertTrue(annotated.contains("[Darcy](/"), "Darcy should carry an override")
        XCTAssertTrue(annotated.contains("Mr."), "untouched words survive verbatim")
        XCTAssertFalse(annotated.contains("[walked]"), "walked was not in the unresolved set")
        XCTAssertFalse(annotated.contains("[home]"))
    }

    func testAnnotationLeavesTextAloneWhenNothingIsUnresolved() {
        let text = "Mr. Darcy walked home."
        XCTAssertEqual(supplement.annotate(text, unresolved: []), text)
    }

    func testAnnotationSkipsWordsItCannotHelpWith() {
        let text = "They travelled to Zzzqqqx."
        let annotated = supplement.annotate(text, unresolved: ["Zzzqqqx"], allowCompounds: false)
        XCTAssertEqual(annotated, text, "an unknown word is left for the engine to handle")
    }

    func testAnnotationPreservesSurroundingPunctuationAndSpacing() {
        let text = "\"Mr. Darcy,\" she said."
        let annotated = supplement.annotate(text, unresolved: ["Darcy"])
        XCTAssertTrue(annotated.contains("\"Mr. [Darcy](/"))
        XCTAssertTrue(annotated.hasSuffix("\" she said."))
    }

    func testAnnotationHandlesRepeatedOccurrences() {
        let text = "Darcy looked at Darcy."
        let annotated = supplement.annotate(text, unresolved: ["Darcy"])
        XCTAssertEqual(
            annotated.components(separatedBy: "[Darcy](/").count - 1, 2,
            "every occurrence needs the override, not just the first"
        )
    }

    func testAnnotationMatchesRegardlessOfCaseInTheUnresolvedSet() {
        let annotated = supplement.annotate("Mr. Darcy walked.", unresolved: ["darcy"])
        XCTAssertTrue(annotated.contains("[Darcy](/"))
    }
}
