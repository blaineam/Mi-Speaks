//
//  ProseTests.swift
//  Mi SpeaksTests
//
//  A sweep of what an actual book contains, run against the engine's real
//  two-stage path. It exists because the contraction bug was found by ear
//  rather than by any test, and the same shape — a word the G2P silently drops
//  or half-resolves — had two more instances hiding behind it.
//
//  The rule these pin: Mi Speaks may mispronounce a word, but it must never
//  swallow one. A dropped word changes what a sentence says.
//

import Misaki
import XCTest
@testable import Mi_Speaks

@MainActor
final class ProseTests: XCTestCase {

    /// The engine's own pipeline: phonemize to find what the lexicon could not
    /// resolve, let the CMUdict supplement annotate those inline, phonemize
    /// again. Testing only the first pass reports failures the app does not
    /// have; testing neither is how these shipped.
    /// One G2P per accent, reused. Each construction parses a 12 MB lexicon,
    /// and building a fresh one per assertion made this class flaky: under that
    /// much repeated allocation a load can come back short, and both the G2P
    /// and the supplement degrade SILENTLY to "this word isn't covered" rather
    /// than failing. The engine caches per accent for the same reason.
    private static var cache: [Bool: G2P] = [:]

    private func g2p(british: Bool) throws -> G2P {
        if let existing = Self.cache[british] { return existing }
        let made = try G2P(british: british, unk: KokoroSpeechEngine.unknownMarker)
        Self.cache[british] = made
        return made
    }

    private func spoken(_ text: String, british: Bool = false) throws -> String {
        let g2p = try g2p(british: british)
        let unresolved = Set(
            g2p(text).tokens
                .filter {
                    let p = $0.phonemes ?? ""
                    return p.isEmpty || p.contains(KokoroSpeechEngine.unknownMarker)
                }
                .map(\.text)
                .filter { $0.rangeOfCharacter(from: .letters) != nil }
        )
        guard !unresolved.isEmpty else { return g2p(text).phonemes }
        return g2p(PhonemeSupplement.shared.annotate(text, unresolved: unresolved)).phonemes
    }

    private func assertNothingDropped(
        _ text: String, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let actual = try spoken(text)
        XCTAssertFalse(
            actual.contains(KokoroSpeechEngine.unknownMarker),
            "\"\(text)\" lost a word: [\(actual)]", file: file, line: line
        )
        XCTAssertFalse(actual.isEmpty, "\"\(text)\" produced nothing", file: file, line: line)
    }

    override func setUp() async throws {
        try await super.setUp()
        PhonemeSupplement.prepare()
    }

    /// CMUdict is ASCII, so an accented word matched nothing and was deleted
    /// mid-sentence. These are ordinary English prose, not loanword trivia.
    func testAccentedWordsAreSpokenNotDropped() throws {
        for text in ["a café on the corner", "her résumé", "Zoë and Chloë",
                     "a naïve façade", "his fiancée", "Renée said so"] {
            try assertNothingDropped(text)
        }
        let cafe = try spoken("a café on the corner")
        XCTAssertTrue(cafe.contains("kəfˈA"), "got [\(cafe)]")
    }

    /// "O'Brien" used to half-resolve — "ˈObˌi" and then nothing — and because
    /// that is not empty, the word was never offered to the supplement. The
    /// unknown marker fixes the detection, and when the tagger hands the name
    /// over whole it now comes out right.
    func testApostropheSurnamesReachTheSupplement() throws {
        let obrien = try spoken("O'Brien and O'Connor arrived")
        XCTAssertTrue(obrien.contains("ObɹˈIɪn"), "got [\(obrien)]")
    }

    /// The remaining gap, measured rather than assumed: NLTagger sometimes
    /// hands back a proper noun in fragments, and INCONSISTENTLY — "O'Brien"
    /// arrives whole in one sentence and as O'B + rien in another. It still
    /// does — that is NLTagger, not something we control — but the name is no
    /// longer lost to it: `annotate` now treats a word as unresolved when the
    /// unresolved FRAGMENTS tile it exactly, so the whole name reaches the
    /// supplement that has always held it.
    ///
    /// This used to assert the loss, with a note to tighten it if the tagger
    /// ever stopped fragmenting. The tagger did not stop; the pipeline stopped
    /// caring, which is the better outcome and what this now pins.
    func testFragmentedProperNounsAreRecovered() throws {
        XCTAssertNotNil(PhonemeSupplement.shared.pronunciation(for: "o'brien"))
        XCTAssertNotNil(PhonemeSupplement.shared.pronunciation(for: "o'connor"))
        XCTAssertNotNil(PhonemeSupplement.shared.pronunciation(for: "l'oreal"))

        // The phrasing that fragments, and the phrasing that does not.
        let alone = try spoken("O'Brien arrived")
        XCTAssertTrue(alone.contains("ObɹˈIɪn"), "got [\(alone)]")
        XCTAssertFalse(alone.contains(KokoroSpeechEngine.unknownMarker), "got [\(alone)]")

        let pair = try spoken("O'Brien and O'Connor arrived")
        XCTAssertTrue(pair.contains("ObɹˈIɪn") && pair.contains("Okˈɑnəɹ"), "got [\(pair)]")
    }

    /// The things a novel is actually made of. Numbers, money, abbreviations
    /// and acronyms were already right; this keeps them that way.
    func testOrdinaryProseSurvivesIntact() throws {
        for text in ["Chapter 12", "in 1987", "page 3 of 400", "$4.99 a month",
                     "Mr. Bennet and Mrs. Gardiner", "Dr. Smith, Jr.",
                     "the U.S. Navy", "NASA and the FBI", "3.5 miles",
                     "a well-read man", "twenty-one years", "self-aware",
                     "she said “hello” quietly", "a pause — then nothing"] {
            try assertNothingDropped(text)
        }
    }

    /// Was a known limitation: a word carrying BOTH an apostrophe and an
    /// accent came out empty even though the supplement held it. The note said
    /// to invert this rather than delete it if it ever started passing, so:
    /// inverted. The fragment-tiling fix closed it too, because the failure was
    /// never the markup — it was that the word never reached the supplement.
    func testApostropheAndAccentTogetherNowWorks() throws {
        let loreal = try spoken("L'Oréal")
        XCTAssertFalse(loreal.isEmpty, "L'Oréal is being dropped again")
        XCTAssertTrue(loreal.contains("lɔɹiˈæl"), "got [\(loreal)]")
    }

    /// The fix must not have cost anything: a word split by a hyphen, a period
    /// or a quote is still separate, because none of those are letters.
    func testSeparatorsStillSeparate() throws {
        // "U.S." is spoken as its letters, and BOTH spacings are acceptable:
        // this machine produces the welded [ðə jˈuˌɛs nˈAvi] and another
        // produces [ðə jˈu.ˈɛs. nˈAvi] from the same input and the same commit.
        //
        // That is not flakiness to be tuned away — NLTagger is an on-device ML
        // model, and its segmentation genuinely differs between environments.
        // Asserting either exact form makes this test pass on one machine and
        // fail on the other, which is precisely what it did. What is invariant,
        // and what actually matters to a listener, is that both letters are
        // spoken and nothing is dropped.
        // Compared with stress marks stripped: the two environments differ in
        // those too (jˈuˌɛs here, jˈu.ˈɛs. there), and where the stress falls
        // inside an initialism is not what this test is about.
        let navy = try spoken("the U.S. Navy")
        let bare = navy.replacingOccurrences(of: "ˈ", with: "")
            .replacingOccurrences(of: "ˌ", with: "")
        XCTAssertTrue(bare.contains("ju"), "the U is missing: [\(navy)]")
        XCTAssertTrue(bare.contains("ɛs"), "the S is missing: [\(navy)]")
        XCTAssertTrue(bare.contains("nAvi"), "Navy is missing: [\(navy)]")
        XCTAssertFalse(
            navy.contains(KokoroSpeechEngine.unknownMarker),
            "a word was dropped: [\(navy)]"
        )

        // A quote that opens a word must not be glued to the word before it.
        let rock = try spoken("rock 'n' roll")
        XCTAssertTrue(rock.contains("ɹˈɑk") && rock.contains("ɹˈOl"), "got [\(rock)]")
    }
}
