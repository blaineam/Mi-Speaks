//
//  ScreenshotModeTests.swift
//  Mi SpeaksTests
//
//  ScreenshotMode stages Premium and a demo book for the App Store captures.
//  It must stay completely inert unless the capture launch argument is
//  present — a launch that granted Premium without it would be a way around
//  the paywall — and when it does run, the staged book must be the real
//  PDF-import path producing a page with the highlighted word and a chapter
//  list.
//

import XCTest
@testable import Mi_Speaks

@MainActor
final class ScreenshotModeTests: XCTestCase {

    // MARK: Production safety

    func testIsInertWithoutTheCaptureLaunchArgument() {
        let args = ProcessInfo.processInfo.arguments
        XCTAssertFalse(args.contains("-MiSpeaksScreenshotScene"))
        XCTAssertFalse(args.contains("-MiSpeaksScreenshotMode"))

        XCTAssertNil(ScreenshotMode.scene)
        XCTAssertFalse(ScreenshotMode.isActive)
        XCTAssertFalse(ScreenshotMode.grantsPremium,
                       "Premium may only be staged inside a screenshot launch")
    }

    func testSceneNamesMatchTheCaptureScript() {
        // Tools/capture_screenshots.sh passes these raw values.
        XCTAssertEqual(ScreenshotMode.Scene(rawValue: "editor"), .editor)
        XCTAssertEqual(ScreenshotMode.Scene(rawValue: "voices"), .voices)
        XCTAssertEqual(ScreenshotMode.Scene(rawValue: "page"), .page)
        XCTAssertEqual(ScreenshotMode.Scene(rawValue: "chapters"), .chapters)
        XCTAssertNil(ScreenshotMode.Scene(rawValue: "premium"))
    }

    // MARK: The staged demo book

    func testStageBookImportsTheDemoPDFWithChaptersAndAHighlight() throws {
        defer { PDFStore.remove(for: ScreenshotMode.demoSpeechID) }

        let book = try XCTUnwrap(ScreenshotMode.stageBook())

        XCTAssertEqual(book.structure.pages.count, 12, "six chapters of two pages each")
        let titles = book.structure.chapters.map(\.title)
        for expected in ["The Lantern Coast", "What the Keeper Wrote", "The Hardware Store",
                         "Ninety-Eight Steps", "Visibility Good", "All Well"] {
            XCTAssertTrue(titles.contains { $0.contains(expected) },
                          "heading detection should find chapter \"\(expected)\" in \(titles)")
        }

        XCTAssertNotEqual(book.highlight.location, NSNotFound)
        XCTAssertGreaterThan(book.highlight.length, 0)
        XCTAssertEqual((book.text as NSString).substring(with: book.highlight),
                       ScreenshotMode.highlightedWord)
        let firstPage = try XCTUnwrap(book.structure.pages.first)
        XCTAssertTrue(NSLocationInRange(book.highlight.location, firstPage.range),
                      "the highlighted word is on the opening page, the one on screen")

        XCTAssertTrue(PDFStore.hasDocument(for: ScreenshotMode.demoSpeechID),
                      "the page view needs the PDF kept beside the speech")
        XCTAssertEqual(PDFStore.structure(for: ScreenshotMode.demoSpeechID), book.structure)
    }

    func testSampleCopyIsNeverEmpty() {
        XCTAssertGreaterThan(SentenceParser.parse(ScreenshotMode.sampleCopy).count, 1)
    }
}
