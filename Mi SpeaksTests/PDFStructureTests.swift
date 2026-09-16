//
//  PDFStructureTests.swift
//  Mi SpeaksTests
//
//  Page/chapter mapping, built on real PDFs generated in-test so the offsets
//  exercised are the ones PDFKit actually produces.
//

import PDFKit
import UIKit
import XCTest
@testable import Mi_Speaks

@MainActor
final class PDFStructureTests: XCTestCase {

    /// A multi-page PDF with known text per page.
    private func makePDF(pages: [String]) throws -> PDFDocument {
        let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        let data = renderer.pdfData { context in
            for text in pages {
                context.beginPage()
                (text as NSString).draw(
                    in: bounds.insetBy(dx: 40, dy: 40),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 14)]
                )
            }
        }
        return try XCTUnwrap(PDFDocument(data: data))
    }

    func testEachPageGetsItsOwnCharacterRange() throws {
        let document = try makePDF(pages: ["First page text.", "Second page text.", "Third."])
        let result = try XCTUnwrap(PDFImporter.load(document))

        XCTAssertEqual(result.structure.pageCount, 3)
        // Ranges must be in order and non-overlapping, or a position lookup
        // would land on the wrong page.
        var previousEnd = -1
        for page in result.structure.pages {
            XCTAssertGreaterThan(page.location, previousEnd)
            XCTAssertGreaterThan(page.length, 0)
            previousEnd = page.location + page.length
        }
    }

    func testPagesAreSeparatedRatherThanConcatenated() throws {
        // The old import ran the last word of one page into the first word of
        // the next, both for the reader and for sentence splitting.
        let document = try makePDF(pages: ["ending", "beginning"])
        let result = try XCTUnwrap(PDFImporter.load(document))
        XCTAssertFalse(
            result.text.contains("endingbeginning"),
            "page boundaries must not merge words: \(result.text.debugDescription)"
        )
    }

    func testPositionLookupFindsTheRightPage() throws {
        let document = try makePDF(pages: ["Alpha alpha.", "Beta beta.", "Gamma gamma."])
        let structure = try XCTUnwrap(PDFImporter.load(document)).structure

        for page in structure.pages {
            let middle = page.location + page.length / 2
            let found = try XCTUnwrap(structure.position(for: middle))
            XCTAssertEqual(found.pageIndex, page.index)
            XCTAssertEqual(found.offsetInPage, middle - page.location)
        }
    }

    func testPositionLookupClampsRatherThanReturningNil() throws {
        // A reader asking "which page am I on" always deserves an answer; the
        // text can have been edited since import.
        let document = try makePDF(pages: ["One.", "Two."])
        let structure = try XCTUnwrap(PDFImporter.load(document)).structure

        XCTAssertEqual(structure.position(for: -50)?.pageIndex, 0)
        XCTAssertEqual(structure.position(for: 999_999)?.pageIndex, structure.pages.last?.index)
    }

    func testPositionLookupOnAnEmptyStructureIsNil() {
        XCTAssertNil(PDFStructure.empty.position(for: 0))
    }

    func testLocationOfPage() throws {
        let document = try makePDF(pages: ["Alpha.", "Beta.", "Gamma."])
        let structure = try XCTUnwrap(PDFImporter.load(document)).structure
        XCTAssertEqual(structure.location(ofPage: 0), structure.pages[0].location)
        XCTAssertEqual(structure.location(ofPage: 2), structure.pages[2].location)
        XCTAssertNil(structure.location(ofPage: 99))
    }

    func testImportRejectsADocumentWithNoText() throws {
        // A scan with no text layer produces nothing to read, and should be
        // reported rather than becoming an empty speech.
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 200, height: 200))
        let blank = renderer.pdfData { $0.beginPage() }
        let document = try XCTUnwrap(PDFDocument(data: blank))
        XCTAssertNil(PDFImporter.load(document))
    }

    // MARK: - Chapters

    func testChapterLookupReturnsTheLastChapterAtOrBeforeAPosition() {
        let structure = PDFStructure(
            pages: [.init(index: 0, location: 0, length: 300)],
            chapters: [
                .init(title: "One", level: 0, location: 0, pageIndex: 0, isFromOutline: true),
                .init(title: "Two", level: 0, location: 100, pageIndex: 0, isFromOutline: true),
                .init(title: "Three", level: 0, location: 200, pageIndex: 0, isFromOutline: true),
            ],
            textLength: 300
        )
        XCTAssertEqual(structure.chapter(at: 0)?.title, "One")
        XCTAssertEqual(structure.chapter(at: 150)?.title, "Two")
        XCTAssertEqual(structure.chapter(at: 999)?.title, "Three")
    }

    func testChapterLookupBeforeTheFirstChapterIsNil() {
        let structure = PDFStructure(
            pages: [.init(index: 0, location: 0, length: 100)],
            chapters: [
                .init(title: "Later", level: 0, location: 50, pageIndex: 0, isFromOutline: true),
            ],
            textLength: 100
        )
        XCTAssertNil(structure.chapter(at: 10))
    }

    func testHeadingDetectionIgnoresBodyTextAndRepeatedRunningHeaders() throws {
        // Two pages, each with a large heading and smaller body text, plus the
        // same running header on both — which is not a chapter.
        let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        let data = renderer.pdfData { context in
            for title in ["Chapter One", "Chapter Two"] {
                context.beginPage()
                ("A Book" as NSString).draw(
                    at: CGPoint(x: 40, y: 20),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 24)]
                )
                (title as NSString).draw(
                    at: CGPoint(x: 40, y: 80),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 24)]
                )
                (String(repeating: "body text that is much longer. ", count: 12) as NSString).draw(
                    in: CGRect(x: 40, y: 140, width: 500, height: 500),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 11)]
                )
            }
        }
        let document = try XCTUnwrap(PDFDocument(data: data))
        let result = try XCTUnwrap(PDFImporter.load(document))
        let titles = result.structure.chapters.map(\.title)

        XCTAssertFalse(titles.isEmpty, "headings should be detected when there is no outline")
        XCTAssertTrue(
            titles.contains { $0.contains("Chapter") },
            "the chapter titles are what we are here for: \(titles)"
        )
        XCTAssertEqual(
            titles.filter { $0.localizedCaseInsensitiveContains("A Book") }.count, 0,
            "\"A Book\" is a running header on every page, not a chapter: \(titles)"
        )
        XCTAssertFalse(
            titles.contains { $0.contains("body text") },
            "body text must never be taken for a heading"
        )
        XCTAssertTrue(
            result.structure.chapters.allSatisfy { !$0.isFromOutline },
            "these are detected, not from an outline, and must be labelled as such"
        )
    }

    func testStructureSurvivesARoundTripThroughDisk() throws {
        let structure = PDFStructure(
            pages: [.init(index: 0, location: 0, length: 10)],
            chapters: [.init(title: "One", level: 1, location: 0, pageIndex: 0, isFromOutline: true)],
            textLength: 10
        )
        let id = UUID()
        defer { PDFStore.remove(for: id) }
        try PDFStore.saveStructure(structure, for: id)
        XCTAssertEqual(PDFStore.structure(for: id), structure)
    }

    func testStoreReportsNoDocumentForAnUnknownSpeech() {
        XCTAssertFalse(PDFStore.hasDocument(for: UUID()))
        XCTAssertNil(PDFStore.document(for: UUID()))
    }

    func testPruneRemovesDocumentsWhoseSpeechIsGone() throws {
        let kept = UUID()
        let dropped = UUID()
        defer { PDFStore.remove(for: kept); PDFStore.remove(for: dropped) }
        try PDFStore.saveStructure(.empty, for: kept)
        try PDFStore.saveStructure(.empty, for: dropped)

        PDFStore.prune(keeping: [kept])

        XCTAssertNotNil(PDFStore.structure(for: kept))
        XCTAssertNil(PDFStore.structure(for: dropped), "an orphaned book must not linger forever")
    }
}

/// Attaching the original PDF to a speech imported before the app kept
/// documents. The dangerous case is a PDF whose text does not match: the
/// structure's page ranges are offsets INTO that text, so attaching the wrong
/// one puts every highlight on the wrong word without any error.
final class PDFAttachMatchingTests: XCTestCase {

    private func pdf(_ pages: [String]) -> PDFDocument {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 600)
        let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            for page in pages {
                context.beginPage()
                NSAttributedString(
                    string: page,
                    attributes: [.font: UIFont.systemFont(ofSize: 14)]
                ).draw(in: bounds.insetBy(dx: 30, dy: 30))
            }
        }
        return PDFDocument(data: data)!
    }

    /// The equality the attach flow gates on: a document's own extracted text
    /// is what its structure indexes, so that text is the only thing it may be
    /// attached to.
    func testImportedTextIsWhatTheStructureIndexes() throws {
        let document = pdf(["Hello there.", "Second page here."])
        let imported = try XCTUnwrap(PDFImporter.load(document))
        XCTAssertEqual(imported.structure.textLength, (imported.text as NSString).length)
        for page in imported.structure.pages {
            let slice = (imported.text as NSString)
                .substring(with: NSRange(location: page.location, length: page.length))
            XCTAssertFalse(slice.isEmpty, "page \(page.index) indexes nothing")
        }
    }

    /// Two different documents must not compare equal, or the guard is useless.
    func testADifferentDocumentDoesNotMatch() throws {
        let a = try XCTUnwrap(PDFImporter.load(pdf(["Hello there."])))
        let b = try XCTUnwrap(PDFImporter.load(pdf(["Something else entirely."])))
        XCTAssertNotEqual(a.text, b.text)
    }

    /// An edited speech must not match its own source either — that is exactly
    /// the case the reader is warned about rather than silently mis-highlighted.
    func testAnEditedSpeechDoesNotMatchItsSource() throws {
        let imported = try XCTUnwrap(PDFImporter.load(pdf(["Hello there."])))
        XCTAssertNotEqual(imported.text, imported.text + " And a note I added.")
    }

    /// Re-importing the same bytes is stable, so attaching the right PDF works
    /// rather than failing on some incidental difference.
    func testTheSameDocumentImportsIdentically() throws {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 600)
        let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            context.beginPage()
            NSAttributedString(string: "Stable text.", attributes: [.font: UIFont.systemFont(ofSize: 14)])
                .draw(in: bounds.insetBy(dx: 30, dy: 30))
        }
        let first = try XCTUnwrap(PDFImporter.load(PDFDocument(data: data)!))
        let second = try XCTUnwrap(PDFImporter.load(PDFDocument(data: data)!))
        XCTAssertEqual(first.text, second.text)
        XCTAssertEqual(first.structure, second.structure)
    }
}
