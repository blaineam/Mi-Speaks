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
