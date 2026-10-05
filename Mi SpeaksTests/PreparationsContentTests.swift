//
//  PreparationsContentTests.swift
//  Mi SpeaksTests
//
//  What Preparations actually extracts — the text, not merely that a
//  completion fired. These are the paths a share-extension image or a PDF
//  already in the app's own containers takes: plain file URLs with no
//  security scope.
//

import PDFKit
import UIKit
import XCTest
@testable import Mi_Speaks

final class PreparationsContentTests: XCTestCase {

    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("preparations-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: scratch)
    }

    private func writePDF(_ pages: [String], named name: String = "doc.pdf") throws -> URL {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 420, height: 300))
        let data = renderer.pdfData { context in
            for text in pages {
                context.beginPage()
                (text as NSString).draw(at: CGPoint(x: 20, y: 20), withAttributes: [.font: UIFont.systemFont(ofSize: 18)])
            }
        }
        let url = scratch.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func textImage(_ text: String) -> UIImage {
        let size = CGSize(width: 900, height: 220)
        return UIGraphicsImageRenderer(size: size).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            (text as NSString).draw(at: CGPoint(x: 30, y: 60), withAttributes: [
                .font: UIFont.boldSystemFont(ofSize: 80), .foregroundColor: UIColor.black,
            ])
        }
    }

    private func batch(_ urls: [URL]) async -> String {
        await withCheckedContinuation { continuation in
            Preparations().batch(urls) { continuation.resume(returning: $0) }
        }
    }

    // MARK: OCR

    func testOCRReturnsTheWordsInTheImage() async throws {
        let cgImage = try XCTUnwrap(textImage("HELLO LIGHTHOUSE").cgImage)
        let text: String = await withCheckedContinuation { continuation in
            Preparations().image(cgImage) { continuation.resume(returning: $0) }
        }
        XCTAssertTrue(text.uppercased().contains("HELLO"), text)
        XCTAssertTrue(text.uppercased().contains("LIGHTHOUSE"), text)
    }

    func testOCROfABlankImageIsEmpty() async throws {
        let blank = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 200)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        }
        let cgImage = try XCTUnwrap(blank.cgImage)
        let text: String = await withCheckedContinuation { continuation in
            Preparations().image(cgImage) { continuation.resume(returning: $0) }
        }
        XCTAssertEqual(text.trimmingCharacters(in: .whitespacesAndNewlines), "")
    }

    // MARK: PDFs

    func testPDFImportReadsEveryPageOfAFileInOurOwnContainer() throws {
        let url = try writePDF(["The first page.", "The second page."])
        let imported = try XCTUnwrap(Preparations().pdfImport(file: url))
        XCTAssertTrue(imported.text.contains("The first page."))
        XCTAssertTrue(imported.text.contains("The second page."))
        XCTAssertEqual(imported.structure.pageCount, 2)
    }

    func testPlainPDFTextMatchesTheImport() throws {
        let url = try writePDF(["The first page.", "The second page."])
        XCTAssertEqual(Preparations().pdf(file: url), Preparations().pdfImport(file: url)?.text,
                       "one extractor for both paths")
    }

    // MARK: batch (share-extension files)

    func testBatchReadsAnImageFileWithoutSecurityScope() async throws {
        // The share extension writes shared image DATA to a temporary file and
        // hands that plain URL to batch.
        let url = scratch.appendingPathComponent("shared.png")
        try XCTUnwrap(textImage("SHARED SIGN").pngData()).write(to: url)

        let text = await batch([url])

        XCTAssertTrue(text.uppercased().contains("SIGN"), "OCR text from a shared image: \(text)")
    }

    func testBatchRefusesNonFileURLs() async {
        let text = await batch([URL(string: "https://example.com/image.png")!])
        XCTAssertEqual(text, "")
    }

    func testBatchOfAMissingFileIsEmpty() async {
        let text = await batch([scratch.appendingPathComponent("gone.png")])
        XCTAssertEqual(text, "")
    }
}
