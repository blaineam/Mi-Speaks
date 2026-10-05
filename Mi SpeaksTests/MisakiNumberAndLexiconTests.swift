//
//  MisakiNumberAndLexiconTests.swift
//  Mi SpeaksTests
//
//  The vendored Misaki package (Packages/Kokoro) has no test target of its
//  own, and resolving it standalone would pull MLX over the network, so its
//  pure-Swift pieces are tested here, in the hermetic app suite: how numbers
//  are spoken by Studio Voices (cardinals, ordinals, years), and the lexicon
//  that every Studio Voice word goes through.
//

import Misaki
import XCTest

final class MisakiNumberToWordsTests: XCTestCase {

    func testCardinals() {
        XCTAssertEqual(NumberToWords.cardinal(0), "zero")
        XCTAssertEqual(NumberToWords.cardinal(7), "seven")
        XCTAssertEqual(NumberToWords.cardinal(13), "thirteen")
        XCTAssertEqual(NumberToWords.cardinal(40), "forty")
        XCTAssertEqual(NumberToWords.cardinal(42), "forty-two")
        XCTAssertEqual(NumberToWords.cardinal(100), "one hundred")
        XCTAssertEqual(NumberToWords.cardinal(101), "one hundred one")
        XCTAssertEqual(NumberToWords.cardinal(999), "nine hundred ninety-nine")
        XCTAssertEqual(NumberToWords.cardinal(1_000), "one thousand")
        XCTAssertEqual(NumberToWords.cardinal(1_234), "one thousand two hundred thirty-four")
        XCTAssertEqual(NumberToWords.cardinal(1_000_000), "one million")
        XCTAssertEqual(NumberToWords.cardinal(2_500_017), "two million five hundred thousand seventeen")
        XCTAssertEqual(NumberToWords.cardinal(3_000_000_000), "three billion")
    }

    func testNegativesAreSpokenWithMinus() {
        XCTAssertEqual(NumberToWords.cardinal(-5), "minus five")
        XCTAssertEqual(NumberToWords.ordinal(-1), "minus first")
        XCTAssertEqual(NumberToWords.year(-44), "minus forty-four")
    }

    func testTheExtremesDoNotTrap() {
        XCTAssertEqual(
            NumberToWords.cardinal(Int64.min),
            "minus nine quintillion two hundred twenty-three quadrillion three hundred seventy-two trillion "
            + "thirty-six billion eight hundred fifty-four million seven hundred seventy-five thousand eight hundred eight"
        )
        XCTAssertTrue(NumberToWords.ordinal(Int64.min).hasSuffix("eighth"))
        XCTAssertTrue(NumberToWords.cardinal(Int64.max).hasPrefix("nine quintillion"))
        XCTAssertTrue(NumberToWords.year(Int64.min).hasPrefix("minus nine quintillion"))
    }

    func testOrdinals() {
        XCTAssertEqual(NumberToWords.ordinal(1), "first")
        XCTAssertEqual(NumberToWords.ordinal(2), "second")
        XCTAssertEqual(NumberToWords.ordinal(3), "third")
        XCTAssertEqual(NumberToWords.ordinal(12), "twelfth")
        XCTAssertEqual(NumberToWords.ordinal(20), "twentieth")
        XCTAssertEqual(NumberToWords.ordinal(21), "twenty-first")
        XCTAssertEqual(NumberToWords.ordinal(99), "ninety-ninth")
        XCTAssertEqual(NumberToWords.ordinal(100), "one hundredth")
        XCTAssertEqual(NumberToWords.ordinal(103), "one hundred third")
        XCTAssertEqual(NumberToWords.ordinal(1_000), "one thousandth")
        XCTAssertEqual(NumberToWords.ordinal(1_001), "one thousand first")
    }

    func testYearsAreReadTheWayPeopleSayThem() {
        XCTAssertEqual(NumberToWords.year(1984), "nineteen eighty-four")
        XCTAssertEqual(NumberToWords.year(1900), "nineteen hundred")
        XCTAssertEqual(NumberToWords.year(1905), "nineteen oh-five")
        XCTAssertEqual(NumberToWords.year(2000), "two thousand")
        XCTAssertEqual(NumberToWords.year(2001), "two thousand one")
        XCTAssertEqual(NumberToWords.year(2009), "two thousand nine")
        XCTAssertEqual(NumberToWords.year(2010), "twenty ten")
        XCTAssertEqual(NumberToWords.year(2026), "twenty twenty-six")
        // Outside four digits a "year" is just a number.
        XCTAssertEqual(NumberToWords.year(476), "four hundred seventy-six")
        XCTAssertEqual(NumberToWords.year(12_000), "twelve thousand")
    }

    func testStringEntryPointsParseOrRefuse() {
        XCTAssertEqual(NumberToWords.cardinal("42"), "forty-two")
        XCTAssertEqual(NumberToWords.ordinal("3"), "third")
        XCTAssertEqual(NumberToWords.year("1999"), "nineteen ninety-nine")
        XCTAssertEqual(NumberToWords.cardinal("-8"), "minus eight")
        XCTAssertNil(NumberToWords.cardinal("forty"))
        XCTAssertNil(NumberToWords.cardinal("4.5"), "decimals are not integers")
        XCTAssertNil(NumberToWords.year(""))
        XCTAssertNil(NumberToWords.ordinal("99999999999999999999"), "overflow is refused, not wrapped")
    }
}

final class MisakiLexiconTests: XCTestCase {

    // One load per class — each lexicon is ~90k entries.
    nonisolated(unsafe) private static var us: Lexicon?
    nonisolated(unsafe) private static var gb: Lexicon?

    override class func setUp() {
        super.setUp()
        us = try? Lexicon(british: false)
        gb = try? Lexicon(british: true)
    }

    private func american() throws -> Lexicon { try XCTUnwrap(Self.us, "US lexicon failed to load or validate") }
    private func british() throws -> Lexicon { try XCTUnwrap(Self.gb, "GB lexicon failed to load or validate") }

    func testBothShippedLexiconsLoadAndValidate() throws {
        // init throws on a missing, truncated (<50k entries) or out-of-vocabulary
        // resource, so loading at all is the integrity check.
        XCTAssertFalse(try american().british)
        XCTAssertTrue(try british().british)
    }

    func testKnownWordsAndUnknownOnes() throws {
        let lexicon = try american()
        XCTAssertTrue(lexicon.isKnown("hello", tag: nil))
        XCTAssertTrue(lexicon.isKnown("Hello", tag: nil), "capitalized forms are grown from lower-case entries")
        XCTAssertTrue(lexicon.isKnown("lighthouse", tag: "NN"))
        XCTAssertFalse(lexicon.isKnown("zxqvbn", tag: nil))
        XCTAssertTrue(lexicon.isKnown("ZXQV", tag: nil), "an all-caps unknown reads as an acronym, spelled out")
        XCTAssertTrue(lexicon.isKnown("x", tag: nil), "single letters are always speakable")
    }

    func testParentTags() {
        XCTAssertEqual(Lexicon.parentTag(for: "VBD"), "VERB")
        XCTAssertEqual(Lexicon.parentTag(for: "NNS"), "NOUN")
        XCTAssertEqual(Lexicon.parentTag(for: "RB"), "ADV")
        XCTAssertEqual(Lexicon.parentTag(for: "JJR"), "ADJ")
        XCTAssertEqual(Lexicon.parentTag(for: "DT"), "DT")
        XCTAssertNil(Lexicon.parentTag(for: nil))
    }

    func testPluralSuffixFollowsTheFinalSound() throws {
        let us = try american()
        XCTAssertEqual(us.pluralSuffix("kæt"), "kæts", "voiceless stop → s")
        XCTAssertEqual(us.pluralSuffix("dɔɡ"), "dɔɡz", "voiced → z")
        XCTAssertEqual(us.pluralSuffix("bʌs"), "bʌsᵻz", "sibilant → schwa-z (US)")
        XCTAssertEqual(try british().pluralSuffix("bʌs"), "bʌsɪz", "sibilant → ɪz (GB)")
        XCTAssertNil(us.pluralSuffix(nil))
        XCTAssertNil(us.pluralSuffix(""))
    }

    func testPastTenseSuffixFollowsTheFinalSound() throws {
        let us = try american()
        XCTAssertEqual(us.edSuffix("wɔk"), "wɔkt", "voiceless → t")
        XCTAssertEqual(us.edSuffix("pleɪ"), "pleɪd", "voiced → d")
        XCTAssertEqual(us.edSuffix("nid"), "nidᵻd", "d → ᵻd (US)")
        XCTAssertEqual(try british().edSuffix("nid"), "nidɪd", "d → ɪd (GB)")
        XCTAssertEqual(try british().edSuffix("wɒnt"), "wɒntɪd", "t → ɪd (GB)")
        XCTAssertNil(us.edSuffix(nil))
    }

    func testProgressiveSuffix() throws {
        let us = try american()
        XCTAssertEqual(us.ingSuffix("wɔk"), "wɔkɪŋ")
        XCTAssertNil(try british().ingSuffix("kə"), "GB refuses a stem ending in schwa")
        XCTAssertNil(us.ingSuffix(nil))
    }

    func testG2PSpeaksNumbersAsWords() throws {
        let g2p = try G2P()
        let (digits, _) = g2p("I was born in 1984.")
        let (words, _) = g2p("I was born in nineteen eighty four.")
        XCTAssertFalse(digits.isEmpty)
        XCTAssertFalse(digits.contains("1"), "digits must be phonemized, never passed through: \(digits)")
        XCTAssertFalse(digits.contains("❓"), "no unknown marker for a plain year: \(digits)")
        XCTAssertEqual(digits, words, "a year is read the way it is written out")
    }
}
