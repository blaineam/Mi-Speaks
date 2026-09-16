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
