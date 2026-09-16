//
//  SentenceParserTests.swift
//  Mi SpeaksTests
//

import XCTest
@testable import Mi_Speaks

/// A document with no sentence-ending punctuation used to become ONE sentence
/// for its entire length, and the render-ahead buffer renders a whole sentence
/// before any of it can play. Measured on device: a single render took 17.6
/// seconds, during which the app looked like it had simply failed to start.
final class OverlongSentenceTests: XCTestCase {

    /// The address block that produced the 17.6s render: capitals, line breaks,
    /// no terminator anywhere.
    private var resume: String {
        (0..<40).map { "LINE \($0) OF A DOCUMENT WITH NO PUNCTUATION AT ALL" }
            .joined(separator: "\n")
    }

    func testNoRenderUnitExceedsTheLatencyBound() {
        for sentence in SentenceParser.parse(resume) {
            XCTAssertLessThanOrEqual(
                sentence.range.length,
                SentenceParser.maxRenderableLength,
                "a \(sentence.range.length)-character unit is a \(sentence.range.length / 200)s wait for first audio"
            )
        }
    }

    /// Splitting must not lose or duplicate text: the ranges are offsets the
    /// playback position, the highlight and the PDF page mapping all index into.
    func testRangesStayContiguousAndInBounds() {
        let text = resume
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

    /// It splits at line breaks where they exist, so the pieces are phrases
    /// rather than arbitrary cuts.
    func testSplitsAtLineBreaksWhenAvailable() {
        let sentences = SentenceParser.parse(resume)
        let fragmentsEndingMidWord = sentences.filter { sentence in
            guard let last = sentence.text.last else { return false }
            return last.isLetter && sentence.range.length == SentenceParser.maxRenderableLength
        }
        XCTAssertTrue(fragmentsEndingMidWord.isEmpty, "cut mid-word despite line breaks being available")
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
            XCTAssertLessThanOrEqual(sentence.range.length, SentenceParser.maxRenderableLength)
        }
    }
}
