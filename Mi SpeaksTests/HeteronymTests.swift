//
//  HeteronymTests.swift
//  Mi SpeaksTests
//
//  "read" is the word this app says most often about itself, and Kokoro said
//  it wrong.
//
//  Misaki's gold lexicon carries both pronunciations keyed by part of speech —
//  DEFAULT "ɹˈid" and VBD/VBN "ɹˈɛd" — but the Swift port's tag mapping infers
//  a past tense from an "-ed" suffix, which "read" does not have. So every
//  "I have read it" came out as "I have reed it", including in the voice
//  samples on the website.
//
//  These tests pin the contexts the disambiguator claims (perfect and passive)
//  AND the ones it deliberately does not (bare simple past, plain present), so
//  the next person to touch it knows which half is a known limitation rather
//  than an oversight.
//

import Misaki
import XCTest
@testable import Mi_Speaks

@MainActor
final class HeteronymTests: XCTestCase {

    /// "ɛ" is the vowel of "red"; "i" is the vowel of "reed".
    private func phonemes(_ text: String, british: Bool = false) throws -> String {
        let g2p = try G2P(british: british, unk: "")
        return g2p(text).phonemes
    }

    private func saysRed(_ text: String) throws -> Bool {
        try phonemes(text).contains("ɹˈɛd")
    }

    func testPerfectTenseReadIsPronouncedRed() throws {
        XCTAssertTrue(try saysRed("I have read that article."))
        XCTAssertTrue(try saysRed("She has read it twice."))
        XCTAssertTrue(try saysRed("He had read the whole chapter."))
        XCTAssertTrue(try saysRed("Having read the report, she left."))
    }

    func testNegationAndAdverbsDoNotBreakTheAuxiliary() throws {
        XCTAssertTrue(try saysRed("I had never read it."))
        XCTAssertTrue(try saysRed("We have already read this."))
        XCTAssertTrue(try saysRed("They had not yet read the notes."))
    }

    func testInvertedQuestionsStillFindTheAuxiliary() throws {
        XCTAssertTrue(try saysRed("Have you read it?"))
    }

    func testPassiveReadIsPronouncedRed() throws {
        XCTAssertTrue(try saysRed("The letter was read aloud."))
        XCTAssertTrue(try saysRed("These books are read everywhere."))
    }

    func testPresentTenseReadIsStillPronouncedReed() throws {
        XCTAssertFalse(try saysRed("I read books every morning."))
        XCTAssertFalse(try saysRed("Please read this to me."))
        XCTAssertFalse(try saysRed("I want to read it."))
        XCTAssertFalse(try saysRed("Mi Speaks will read anything aloud."))
    }

    /// The known limitation, pinned on purpose: bare simple past needs a
    /// tense-aware tagger. If this ever starts passing, the disambiguator got
    /// better and this expectation should be inverted — not deleted.
    func testBareSimplePastIsAKnownLimitation() throws {
        XCTAssertFalse(
            try saysRed("She read the book yesterday."),
            "bare simple past is not disambiguated; see EnglishG2P.contextualPastForms"
        )
    }

    /// The passage the website's voice samples actually speak. It was
    /// re-rendered because of this exact word, so pin the text itself rather
    /// than a paraphrase of it — a future edit to the passage that reintroduces
    /// an undisambiguated "read" should fail here, not on the website.
    func testTheWebsiteSamplePassageSaysRed() throws {
        let spoken = try phonemes(WebsiteSampleRenderer.passage)
        XCTAssertTrue(spoken.contains("ɹˈɛd"), "\"have read\" must be the past participle")
        XCTAssertFalse(spoken.contains("ɹˈid"), "nothing in the passage should say \"reed\"")
    }

    func testBritishLexiconGetsTheSameTreatment() throws {
        XCTAssertTrue(try phonemes("I have read it.", british: true).contains("ɹˈɛd"))
        XCTAssertFalse(try phonemes("I read it every day.", british: true).contains("ɹˈɛd"))
    }

    /// A sentence boundary must stop the search, or the auxiliary in one
    /// sentence reaches into the next.
    func testAnAuxiliaryDoesNotReachAcrossASentence() throws {
        XCTAssertFalse(try saysRed("I have books. Read them to me."))
    }
}
