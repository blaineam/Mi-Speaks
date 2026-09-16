//
//  SentenceParserTests.swift
//  Mi SpeaksTests
//

import XCTest
@testable import Mi_Speaks

/// A document with no sentence-ending punctuation used to become ONE sentence
/// for its entire length, and the render-ahead buffer renders a whole unit
/// before any of it can play. Measured on device: a single render took 17.6
/// seconds, during which the app looked like it had simply failed to start.
///
/// The first fix bounded CHARACTERS, which was the wrong variable — see
/// `maxSpokenSeconds`. A utility bill stayed one 26-second unit while passing a
/// 280-character cap comfortably.
final class OverlongSentenceTests: XCTestCase {

    /// The address block that produced the 17.6s render: capitals, line breaks,
    /// no terminator anywhere.
    private var resume: String {
        (0..<40).map { "LINE \($0) OF A DOCUMENT WITH NO PUNCTUATION AT ALL" }
            .joined(separator: "\n")
    }

    /// The bill that a character cap could not see: short lines, dense digits.
    private var bill: String {
        """
        Taxes and Other 0.24
        Total Electric Charges 142.87
        Gas Delivery Charges 18.42
        Procurement 11.06
        Public Purpose Programs 2.14
        Total Gas Charges 31.62
        Current Electric Charges 142.87
        Current Gas Charges 31.62
        Total Amount Due 174.49
        """
    }

    func testNoRenderUnitExceedsTheLatencyBound() {
        for text in [resume, bill] {
            for sentence in SentenceParser.parse(text) {
                let seconds = SentenceParser.estimatedSpokenSeconds(sentence.text)
                XCTAssertLessThanOrEqual(
                    seconds,
                    SentenceParser.maxSpokenSeconds,
                    "a \(Int(seconds))s unit is a \(Int(seconds))s wait for first audio: \(sentence.text)"
                )
            }
        }
    }

    /// The regression the character cap missed. This whole bill is 230
    /// characters — under the old 280 cap — and 26 seconds of speech.
    func testDigitHeavyTextIsBoundedByDurationNotLength() {
        let sentences = SentenceParser.parse(bill)
        XCTAssertGreaterThan(
            sentences.count, 1,
            "a bill under the old character cap must still be split, because digits are spoken long"
        )
        XCTAssertLessThan(bill.count, 280, "precondition: this text passed the old character cap")
    }

    /// Splitting must not lose or duplicate text: the ranges are offsets the
    /// playback position, the highlight and the PDF page mapping all index into.
    func testRangesStayContiguousAndInBounds() {
        for text in [resume, bill] {
            let sentences = SentenceParser.parse(text)
            XCTAssertFalse(sentences.isEmpty)
            var expected = sentences[0].range.location
            for sentence in sentences {
                XCTAssertEqual(sentence.range.location, expected, "a gap or overlap in the ranges")
                expected = sentence.range.location + sentence.range.length
                XCTAssertLessThanOrEqual(
                    sentence.range.location + sentence.range.length,
                    (text as NSString).length,
                    "range runs past the end of the text"
                )
            }
        }
    }

    /// It splits at line breaks where they exist, so the pieces are phrases
    /// rather than arbitrary cuts.
    func testSplitsAtLineBreaksWhenAvailable() {
        for sentence in SentenceParser.parse(resume) {
            // Every line of `resume` ends at a newline, so no piece should end
            // in the middle of a word.
            let trimmed = sentence.text
            guard let last = trimmed.last, last.isLetter else { continue }
            XCTAssertTrue(
                resume.contains(trimmed + "\n") || resume.hasSuffix(trimmed),
                "cut mid-word despite line breaks being available: \(trimmed)"
            )
        }
    }

    /// Ordinary prose is untouched: it already has terminators well inside the
    /// bound, and re-splitting it would make the highlight jumpy for no gain.
    func testOrdinaryProseIsUnchanged() {
        let prose = "The road went down to the water. It had not changed. She parked where the asphalt gave out."
        let sentences = SentenceParser.parse(prose)
        XCTAssertEqual(sentences.count, 3)
    }

    /// Text with neither line breaks nor spaces still has to be bounded.
    func testTextWithNoBoundariesIsStillBounded() {
        let runOn = String(repeating: "あ", count: 2000)
        for sentence in SentenceParser.parse(runOn) {
            XCTAssertLessThanOrEqual(
                SentenceParser.estimatedSpokenSeconds(sentence.text),
                SentenceParser.maxSpokenSeconds
            )
        }
    }

    /// The estimator is the thing the bound relies on, so pin it to the
    /// measurements it was calibrated against (Kokoro, af_heart, ±20%).
    func testEstimatorMatchesMeasuredSpeechDuration() {
        let measured: [(String, Double)] = [
            ("The quick brown fox jumps over the lazy dog while the sun sets slowly behind the distant hills and the evening air grows cool and still.", 8.75),
            ("Total Electric Charges 142.87", 4.33),
            ("Account 8123456789-4 Service 1-800-743-5000 Amount 174.49", 14.45),
        ]
        for (text, actual) in measured {
            let estimate = SentenceParser.estimatedSpokenSeconds(text)
            XCTAssertEqual(
                estimate, actual, accuracy: actual * 0.25,
                "estimate \(estimate)s vs measured \(actual)s for: \(text)"
            )
        }
    }
}

/// A table of contents used to become hundreds of one-dot "sentences": the
/// reader showed a column of dots, and each was spoken on its own.
final class DotLeaderTests: XCTestCase {

    private func texts(_ text: String) -> [String] {
        SentenceParser.parse(text).map(\.text)
    }

    private func hasSpeakableText(_ unit: String) -> Bool {
        unit.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
    }

    func testSpacedLeadersDoNotSplit() {
        let toc = "Table of contents\nChapter 1 . . . . . . . . . . 3\nChapter 2 . . . . . . . . . . 12\nChapter 3 . . . . . . . . 20"
        let units = texts(toc)
        XCTAssertTrue(units.allSatisfy(hasSpeakableText), "a unit of nothing but dots: \(units)")
        XCTAssertLessThanOrEqual(units.count, 4, "\(units.count) units for four lines: \(units)")
    }

    func testRunTogetherLeadersDoNotSplit() {
        let toc = "Chapter 1 .......... 3\nChapter 2 .......... 12"
        XCTAssertTrue(texts(toc).allSatisfy(hasSpeakableText))
        XCTAssertFalse(texts(toc).contains { $0.hasPrefix("3") }, "a page number was pushed onto the next entry")
    }

    /// The reader's own screenshot: a heading, then its leader.
    func testHeadingFollowedByALeader() {
        let units = texts("A Scandal in Bohemia\nTable of contents\nChapter 1 . . . . . . . . . . . .\n")
        XCTAssertTrue(units.allSatisfy(hasSpeakableText), "\(units)")
    }

    /// Symbol-only fragments join their neighbour; ranges stay contiguous.
    func testSceneBreaksJoinTheirNeighbour() {
        let text = "The end of one part. * * * The start of the next."
        let sentences = SentenceParser.parse(text)
        XCTAssertEqual(sentences.count, 2, "\(sentences.map(\.text))")
        XCTAssertTrue(sentences.map(\.text).allSatisfy(hasSpeakableText))
        XCTAssertEqual(sentences[0].range.location + sentences[0].range.length, sentences[1].range.location)
    }

    /// Ordinary punctuation is untouched.
    func testEllipsisAndDecimalsBehaveAsBefore() {
        XCTAssertEqual(texts("Wait... What happened? Nothing."), ["Wait...", "What happened?", "Nothing."])
        XCTAssertEqual(texts("Pi is 3.14159 and that is that."), ["Pi is 3.14159 and that is that."])
        XCTAssertEqual(texts("One. Two! Three?"), ["One.", "Two!", "Three?"])
    }

    /// Migration reproduces the old splitting exactly, leaders and all.
    func testLegacySplittingIsStillAvailable() {
        let toc = "Chapter 1 . . . 3"
        let legacy = SentenceParser.parse(toc, boundingSpokenLength: false, joiningLeaders: false).map(\.text)
        XCTAssertTrue(legacy.contains("."), "legacy splitting must still produce the old one-dot units")
    }
}

/// Long prose sentences stay whole, and when one must be split it splits
/// where a reader would pause. At a 7-second bound, the app's own sample
/// sentence appeared in the reader as two rows.
final class ProseSplittingTests: XCTestCase {

    private let sample = "Paste an article, a book chapter, or your own notes — choose a voice you love, press play, and listen hands-free on the go."

    func testTheSampleSentenceIsOneUnit() {
        XCTAssertEqual(SentenceParser.parse(sample).map(\.text), [sample])
    }

    func testAnOrdinaryLongSentenceStaysWhole() {
        let sentence = "She parked where the asphalt gave out and walked the rest, past the boatyard with its hulls up on blocks, past the shuttered ice house."
        XCTAssertEqual(SentenceParser.parse(sentence).count, 1)
    }

    /// Too long for one unit: the cut lands after a comma, not mid-phrase.
    func testAnOverlongSentenceSplitsAtAClause() {
        let long = (0..<8).map { "the \($0 + 1)th clause of a very long and winding sentence" }.joined(separator: ", ") + "."
        let units = SentenceParser.parse(long)
        XCTAssertGreaterThan(units.count, 1)
        for unit in units.dropLast() {
            XCTAssertTrue(unit.text.hasSuffix(","), "cut mid-phrase: \"\(unit.text)\"")
        }
    }

    /// Hard-wrapped PDF prose: the line breaks are page edges, so a comma is
    /// still the preferred cut.
    func testHardWrappedProsePrefersTheCommaOverTheLineBreak() {
        let wrapped = (0..<8).map { "words that wrap\nat the edge of column \($0)" }.joined(separator: ", ") + "."
        for unit in SentenceParser.parse(wrapped).dropLast() {
            XCTAssertTrue(unit.text.hasSuffix(","), "cut at a page edge: \"\(unit.text)\"")
        }
    }

    /// Migration still reproduces the earlier 7-second, space-first split.
    func testLegacyRulesStillSplitTheSample() {
        let legacy = SentenceParser.parse(sample, joiningLeaders: false)
        XCTAssertEqual(legacy.count, 2)
    }
}
