//
//  PDFTapMappingTests.swift
//  Mi SpeaksTests
//
//  Tapping a PDF page crashed the app on device: PDFKit answered "no character
//  here" with NSNotFound, which is Int.max, and the offset arithmetic
//  overflowed on the main thread.
//

import XCTest
@testable import Mi_Speaks

final class PDFTapMappingTests: XCTestCase {

    func testTapOnTextMapsToAnAbsoluteOffset() {
        XCTAssertEqual(
            PDFTapMapping.offset(pageStart: 1200, character: 42, pageTextLength: 900),
            1242
        )
    }

    func testFirstCharacterOfAPageIsItsStart() {
        XCTAssertEqual(
            PDFTapMapping.offset(pageStart: 1200, character: 0, pageTextLength: 900),
            1200
        )
    }

    /// The crash. NSNotFound is positive, so a `>= 0` check let it through.
    func testNotFoundDoesNotOverflow() {
        XCTAssertNil(
            PDFTapMapping.offset(pageStart: 1200, character: NSNotFound, pageTextLength: 900)
        )
    }

    func testMarginTapIsIgnored() {
        XCTAssertNil(
            PDFTapMapping.offset(pageStart: 1200, character: -1, pageTextLength: 900)
        )
    }

    /// Anything at or past the page's own text can't be on this page.
    func testOffsetPastThePageIsIgnored() {
        XCTAssertNil(
            PDFTapMapping.offset(pageStart: 1200, character: 900, pageTextLength: 900)
        )
        XCTAssertNil(
            PDFTapMapping.offset(pageStart: 1200, character: 5, pageTextLength: 0)
        )
    }
}

/// Tapping a word must read and highlight THAT word. Two things were wrong:
/// PDFKit reports the exact character under the finger (mid-word for most
/// taps), and playback began at the start of the unit the tap fell in.
final class TapStartsAtTheTappedWordTests: XCTestCase {

    private let text = "Total Electric Charges 142.87\nGas Delivery Charges 18.42" as NSString

    func testMidWordTapSnapsToTheWordStart() {
        // the "e" of "Electric" (index 6 is 'E', 8 is 'e')
        XCTAssertEqual(PDFTapMapping.startOfWord(containing: 8, in: text), 6)
    }

    func testTapOnAWordStartStaysPut() {
        XCTAssertEqual(PDFTapMapping.startOfWord(containing: 6, in: text), 6)
    }

    func testTapInTheGapTakesTheFollowingWord() {
        // index 5 is the space between "Total" and "Electric"
        XCTAssertEqual(PDFTapMapping.startOfWord(containing: 5, in: text), 6)
    }

    func testTapAcrossALineBreakTakesTheNextLinesWord() {
        let newline = text.range(of: "\n").location
        XCTAssertEqual(PDFTapMapping.startOfWord(containing: newline, in: text), newline + 1)
    }

    func testFirstAndLastCharactersAreHandled() {
        XCTAssertEqual(PDFTapMapping.startOfWord(containing: 0, in: text), 0)
        XCTAssertEqual(
            PDFTapMapping.startOfWord(containing: text.length - 1, in: text),
            text.range(of: "18.42").location
        )
    }

    /// The clip's word timings are what turn an offset into a playback time.
    func testOffsetMapsToTheTimeOfItsWord() {
        let clip = RenderedClip(
            sentenceIndex: 0,
            url: URL(fileURLWithPath: "/dev/null"),
            duration: 3.0,
            words: [
                SpokenWord(range: NSRange(location: 0, length: 5), start: 0.0, end: 0.5),
                SpokenWord(range: NSRange(location: 6, length: 8), start: 0.5, end: 1.2),
                SpokenWord(range: NSRange(location: 15, length: 7), start: 1.2, end: 1.9),
            ]
        )
        XCTAssertEqual(ClipPlayer.time(of: 6, in: clip), 0.5, accuracy: 0.001)
        // mid-word resolves to that word, not the next
        XCTAssertEqual(ClipPlayer.time(of: 10, in: clip), 0.5, accuracy: 0.001)
        XCTAssertEqual(ClipPlayer.time(of: 15, in: clip), 1.2, accuracy: 0.001)
        // in the gap: falls forward to the next word
        XCTAssertEqual(ClipPlayer.time(of: 14, in: clip), 1.2, accuracy: 0.001)
        // the very start plays from the top rather than seeking
        XCTAssertEqual(ClipPlayer.time(of: 0, in: clip), 0.0, accuracy: 0.001)
    }

    /// A clip with no timings must still play rather than refuse.
    func testClipWithoutWordTimingsPlaysFromTheStart() {
        let clip = RenderedClip(
            sentenceIndex: 0, url: URL(fileURLWithPath: "/dev/null"),
            duration: 1.0, words: []
        )
        XCTAssertEqual(ClipPlayer.time(of: 40, in: clip), 0.0, accuracy: 0.001)
    }
}

/// The lock screen's skip buttons move by chapter.
final class ChapterSkipTests: XCTestCase {

    private let starts = [0, 1_000, 5_000, 9_000]

    func testNextGoesToTheFollowingChapter() {
        XCTAssertEqual(SpeakEasy.nextChapterStart(after: 1_200, in: starts), 5_000)
    }

    func testNextFromExactlyAChapterStartMovesOn() {
        XCTAssertEqual(SpeakEasy.nextChapterStart(after: 1_000, in: starts), 5_000)
    }

    func testNextPastTheLastChapterHasNowhereToGo() {
        XCTAssertNil(SpeakEasy.nextChapterStart(after: 9_500, in: starts))
    }

    /// Well into a chapter, "previous" restarts it — like a music player.
    func testPreviousWellIntoAChapterRestartsIt() {
        XCTAssertEqual(SpeakEasy.previousChapterStart(before: 6_000, in: starts), 5_000)
    }

    /// At the very start of one, it goes to the chapter before, so a double
    /// press walks backwards.
    func testPreviousAtAChapterStartGoesBackOne() {
        XCTAssertEqual(SpeakEasy.previousChapterStart(before: 5_010, in: starts), 1_000)
    }

    func testPreviousInTheFirstChapterStaysThere() {
        XCTAssertEqual(SpeakEasy.previousChapterStart(before: 10, in: starts), 0)
    }

    func testPreviousBeforeAnyChapterGoesToTheFirst() {
        XCTAssertEqual(SpeakEasy.previousChapterStart(before: 50, in: [200, 900]), 200)
    }

    func testNoChaptersMeansNoTarget() {
        XCTAssertNil(SpeakEasy.nextChapterStart(after: 0, in: []))
        XCTAssertNil(SpeakEasy.previousChapterStart(before: 0, in: []))
    }
}

/// Detected chapters are only used when they actually divide the document.
final class NavigableChapterTests: XCTestCase {

    /// The lease: four "chapters" in its first 69 characters of ~6,000.
    func testTitleBlockHeadingsAreNotChapters() {
        let titleBlock = [("Apple Watch Ultra 4", 0), ("GPS + Cellular", 24),
                          ("Black Titanium", 44), ("Burgundy Alpine Loop", 69)]
            .map { (title: $0.0, location: $0.1) }
        XCTAssertTrue(SpeakEasy.navigable(titleBlock, textLength: 6_000).isEmpty)
    }

    func testChaptersSpreadThroughABookAreKept() {
        let book = [0, 20_000, 41_000, 60_000, 80_000].enumerated()
            .map { (title: "Chapter \($0.offset + 1)", location: $0.element) }
        XCTAssertEqual(SpeakEasy.navigable(book, textLength: 100_000).count, 5)
    }

    /// One heading at the top is a title, not navigation.
    func testASingleHeadingAtTheTopIsNotAChapter() {
        XCTAssertTrue(SpeakEasy.navigable([(title: "Title", location: 0)], textLength: 5_000).isEmpty)
    }

    func testNothingInNothingOut() {
        XCTAssertTrue(SpeakEasy.navigable([], textLength: 5_000).isEmpty)
        XCTAssertTrue(SpeakEasy.navigable([(title: "A", location: 0)], textLength: 0).isEmpty)
    }
}

/// The lock screen names the passage being read in a document without chapters.
final class NowPlayingHeadlineTests: XCTestCase {

    func testShortPassageIsUsedWhole() {
        XCTAssertEqual(SpeakEasy.headline("Lessee Address: 15628 Renteria Dr"), "Lessee Address: 15628 Renteria Dr")
    }

    /// PDF passages break mid-phrase; only the first non-empty line is a title.
    func testFirstNonEmptyLineOnly() {
        XCTAssertEqual(SpeakEasy.headline("\n\nBurgundy Alpine Loop -\nM\nLease Agreement"), "Burgundy Alpine Loop -")
    }

    func testWhitespaceRunsCollapse() {
        XCTAssertEqual(SpeakEasy.headline("Total   Amount\tDue"), "Total Amount Due")
    }

    func testLongLinesAreCutAtAWord() {
        let long = String(repeating: "word ", count: 40)
        let headline = SpeakEasy.headline(long, limit: 20)
        XCTAssertEqual(headline, "word word word word…")
    }

    func testEmptyTextHasNoHeadline() {
        XCTAssertEqual(SpeakEasy.headline("  \n \n"), "")
    }
}
