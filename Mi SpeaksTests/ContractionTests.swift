//
//  ContractionTests.swift
//  Mi SpeaksTests
//
//  `NLTagger` splits a word at its apostrophe, so the G2P received "I'm" as
//  I + ' + m and looked each fragment up alone. A bare "m" or "s" resolves to
//  the LETTER, so the engine said "eye EM" for I'm and "ESS house" for
//  "Bennet's house"; "don't" lost its negation entirely and came out as "do",
//  and "can't" came out as silence. Contractions and possessives are
//  everywhere in prose, so this was not a corner case — it was most of a book.
//
//  These tests pin the whole class, including the two things the fix must NOT
//  break: a quotation mark standing on its own, and a plural possessive.
//

import Misaki
import XCTest
@testable import Mi_Speaks

@MainActor
final class ContractionTests: XCTestCase {

    /// Cached per accent: each construction parses a 12 MB lexicon, and doing
    /// that once per assertion is both slow and flaky — a load that comes back
    /// short degrades silently rather than throwing.
    private static var cache: [Bool: G2P] = [:]

    private func phonemes(_ text: String, british: Bool = false) throws -> String {
        // "❓" rather than "" so a deleted word is visible as a failure instead
        // of silently shortening the expectation.
        if Self.cache[british] == nil {
            Self.cache[british] = try G2P(british: british, unk: "❓")
        }
        return Self.cache[british]!(text).phonemes
    }

    private func assertSpoken(
        _ text: String, contains expected: String, british: Bool = false,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let actual = try phonemes(text, british: british)
        XCTAssertTrue(
            actual.contains(expected),
            "\"\(text)\" → [\(actual)], expected to contain [\(expected)]",
            file: file, line: line
        )
        XCTAssertFalse(actual.contains("❓"), "\"\(text)\" dropped a word: [\(actual)]", file: file, line: line)
    }

    func testContractionsKeepTheirMeaning() throws {
        // The worst of them: the negation used to vanish, turning "don't stop"
        // into "do stop".
        try assertSpoken("don't stop", contains: "dˈOnt")
        try assertSpoken("can't wait", contains: "kˈænt")
        try assertSpoken("it's here", contains: "ɪts")
        try assertSpoken("we're late", contains: "wɪɹ")
    }

    func testFirstPersonContractionsAreNotSpelledOut() throws {
        // Each of these used to read the suffix as a letter: "eye EM", "eye ESS".
        for text in ["I'm here", "I've read it", "I'll go", "I'd like that"] {
            let actual = try phonemes(text)
            XCTAssertFalse(actual.contains("ˈɛm"), "\"\(text)\" spelled out M: [\(actual)]")
            XCTAssertFalse(actual.contains("ˈɛs"), "\"\(text)\" spelled out S: [\(actual)]")
            XCTAssertFalse(actual.contains("❓"), "\"\(text)\" dropped a word: [\(actual)]")
        }
    }

    func testPossessivesAreNotSpelledOut() throws {
        // "Bennet's house" was "ESS house": the name was dropped as unknown and
        // the possessive read as the letter.
        let actual = try phonemes("the keeper's log")
        XCTAssertFalse(actual.contains("ˈɛs"), "possessive spelled out: [\(actual)]")
        XCTAssertTrue(actual.contains("kˈipəɹz"), "[\(actual)]")
    }

    func testPluralPossessiveKeepsItsWord() throws {
        try assertSpoken("the dogs' bowls", contains: "dˈɔɡz")
    }

    /// The fix joins fragments only when they are written tight against each
    /// other, so a quote that opens a word is still a quote.
    func testAQuoteIsNotGluedToThePrecedingWord() throws {
        let actual = try phonemes("rock 'n' roll")
        XCTAssertTrue(actual.contains("ɹˈɑk"), "[\(actual)]")
        XCTAssertTrue(actual.contains("ɹˈOl"), "[\(actual)]")
    }

    func testBritishLexiconGetsTheSameTreatment() throws {
        try assertSpoken("I can't stop", contains: "kˈɑːnt", british: true)
    }

    /// Every Studio voice must be able to say its own name. Two of them —
    /// Kokoro named voices after a Muse and a Norse wolf — are in no lexicon at
    /// all and carry hand-written phonemes; the rest must resolve from the
    /// lexicon or the CMUdict supplement. A name that resolves to nothing is
    /// not mispronounced, it is silent.
    func testEveryVoiceCanSayItsOwnName() throws {
        PhonemeSupplement.prepare()
        for voice in StudioVoice.all {
            let spoken = try enginePhonemes(
                "Hi, I'm \(voice.spokenName).", british: voice.accent.isBritish
            )
            XCTAssertFalse(
                spoken.contains("❓"),
                "\(voice.displayName) has no pronunciation anywhere: [\(spoken)]"
            )
        }
    }

    /// The engine's real two stages: phonemize once to find what the lexicon
    /// could not resolve, let the CMUdict supplement annotate those words
    /// inline, then phonemize the annotated text. Testing only the first stage
    /// reports failures the shipping path does not have — which is exactly the
    /// mistake this helper exists to stop.
    private func enginePhonemes(_ text: String, british: Bool = false) throws -> String {
        if Self.cache[british] == nil {
            Self.cache[british] = try G2P(british: british, unk: "❓")
        }
        let g2p = Self.cache[british]!
        let unresolved = Set(
            g2p(text).tokens
                .filter { ($0.phonemes ?? "").isEmpty }
                .map(\.text)
                .filter { $0.rangeOfCharacter(from: .letters) != nil }
        )
        guard !unresolved.isEmpty else { return g2p(text).phonemes }
        return g2p(PhonemeSupplement.shared.annotate(text, unresolved: unresolved)).phonemes
    }
}
