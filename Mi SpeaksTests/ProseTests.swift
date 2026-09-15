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

    override func setUp() {
        super.setUp()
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
    /// arrives whole in "O'Brien and O'Connor arrived" but as O'B + rien in
    /// "O'Brien arrived". Fragments are rejoined when they are adjacent in the
    /// source, which fixes every contraction and possessive, but these
    /// fragments are not adjacent slices by the time they reach that code, so
    /// the name is still lost.
    ///
    /// The pronunciations exist — this is a tokenisation gap, not a data one —
    /// which is what makes it worth pinning rather than forgetting.
    func testTaggerStillFragmentsSomeProperNouns() throws {
        XCTAssertNotNil(PhonemeSupplement.shared.pronunciation(for: "o'brien"))
        XCTAssertNotNil(PhonemeSupplement.shared.pronunciation(for: "o'connor"))
        XCTAssertNotNil(PhonemeSupplement.shared.pronunciation(for: "l'oreal"))
        XCTAssertTrue(
            try spoken("O'Brien arrived").contains(KokoroSpeechEngine.unknownMarker),
            "the tagger stopped fragmenting this — tighten the expectation"
        )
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

    /// Known limitation, pinned on purpose rather than left as a surprise: a
    /// word carrying BOTH an apostrophe and an accent still comes out empty,
    /// even though the supplement holds it (l'oreal → lɔɹiˈæl). Both features
    /// work alone — "O'Brien" and "café" are fixed above — so this is the
    /// inline-override markup, not the lookup. Rare enough in English prose to
    /// leave for now; if this starts passing, the limitation is gone and the
    /// expectation should be inverted, not deleted.
    func testApostropheAndAccentTogetherIsAKnownGap() throws {
        XCTAssertTrue(
            try spoken("L'Oréal").isEmpty,
            "this now works — invert the expectation and drop the caveat"
        )
    }

    /// The fix must not have cost anything: a word split by a hyphen, a period
    /// or a quote is still separate, because none of those are letters.
    func testSeparatorsStillSeparate() throws {
        let navy = try spoken("the U.S. Navy")
        XCTAssertTrue(navy.contains("jˈuˌɛs"), "got [\(navy)]")
        let rock = try spoken("rock 'n' roll")
        XCTAssertTrue(rock.contains("ɹˈɑk") && rock.contains("ɹˈOl"), "got [\(rock)]")
    }
}
