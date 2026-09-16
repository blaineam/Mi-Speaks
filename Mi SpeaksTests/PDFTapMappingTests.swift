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

/// The lock screen uses the chapter menu's chapters, and wrapped headings are
/// one chapter, not several.
final class NavigableChapterTests: XCTestCase {

    private func detected(_ title: String, at location: Int, page: Int = 0) -> PDFStructure.Chapter {
        .init(title: title, level: 0, location: location, pageIndex: page, isFromOutline: false)
    }

    /// Verbatim from the lease on the owner's phone: one large-font title over
    /// four lines, each starting one character after the last ended.
    func testAHeadingWrappedOverLinesIsOneChapter() {
        let lease = [
            detected("(i) Apple Watch Ultra 4", at: 0),
            detected("GPS + Cellular 49mm", at: 24),
            detected("Black Titanium Case with", at: 44),
            detected("Burgundy Alpine Loop -", at: 69),
        ]
        let merged = PDFStructure.mergingWrappedHeadings(lease)
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].location, 0)
        XCTAssertEqual(
            merged[0].title,
            "(i) Apple Watch Ultra 4 GPS + Cellular 49mm Black Titanium Case with Burgundy Alpine Loop -"
        )
    }

    /// Headings separated by body text stay separate.
    func testSeparateHeadingsAreKept() {
        let book = [detected("Chapter One", at: 0), detected("Chapter Two", at: 5_000, page: 3)]
        XCTAssertEqual(PDFStructure.mergingWrappedHeadings(book).count, 2)
        let samePage = [detected("Introduction", at: 0), detected("Background", at: 400)]
        XCTAssertEqual(PDFStructure.mergingWrappedHeadings(samePage).count, 2)
    }

    /// The document's own outline is authored; it is never second-guessed.
    func testOutlineEntriesAreNeverJoined() {
        let outline = [
            PDFStructure.Chapter(title: "Part One", level: 0, location: 0, pageIndex: 0, isFromOutline: true),
            PDFStructure.Chapter(title: "Chapter 1", level: 0, location: 9, pageIndex: 0, isFromOutline: true),
        ]
        XCTAssertEqual(PDFStructure.mergingWrappedHeadings(outline).count, 2)
    }

    /// Structures saved before the fix are corrected when loaded.
    func testLoadingNormalizesAStoredStructure() {
        let stored = PDFStructure(
            pages: [.init(index: 0, location: 0, length: 7_916)],
            chapters: [detected("Line one", at: 0), detected("line two", at: 9)],
            textLength: 7_916
        )
        XCTAssertEqual(stored.normalized.chapters.map(\.title), ["Line one line two"])
    }

    /// The lock screen navigates by the menu's chapters when there are two or
    /// more; a lone chapter is the document's title.
    func testNavigationNeedsAtLeastTwoChapters() {
        XCTAssertTrue(SpeakEasy.navigable([]).isEmpty)
        XCTAssertTrue(SpeakEasy.navigable([(title: "Title", location: 0)]).isEmpty)
        let two = [(title: "One", location: 0), (title: "Two", location: 900)]
        XCTAssertEqual(SpeakEasy.navigable(two).map(\.location), [0, 900])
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
