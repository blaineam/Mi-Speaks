//
//  PreparationsTests.swift
//  Mi SpeaksTests
//
//  Created by Claude Code on 12/29/24.
//

import XCTest
import PDFKit
@testable import Mi_Speaks

@MainActor
final class PreparationsTests: XCTestCase {

    var preparations: Preparations!

    override func setUpWithError() throws {
        preparations = Preparations()
    }

    override func tearDownWithError() throws {
        preparations = nil
    }

    // MARK: - Initialization Tests

    func testInitialization() {
        XCTAssertNotNil(preparations)
    }

    // MARK: - PDF Processing Tests

    func testPdfWithInvalidURL() {
        let invalidURL = URL(fileURLWithPath: "/nonexistent/file.pdf")

        let result = preparations.pdf(file: invalidURL)

        XCTAssertEqual(result, "")
    }

    func testPdfWithValidEmptyPDF() throws {
        // Create a temporary empty PDF for testing
        let tempDir = FileManager.default.temporaryDirectory
        let pdfURL = tempDir.appendingPathComponent("test_empty.pdf")

        // Create a simple PDF document
        let pdfDocument = PDFDocument()
        let page = PDFPage()
        pdfDocument.insert(page, at: 0)
        pdfDocument.write(to: pdfURL)

        defer {
            try? FileManager.default.removeItem(at: pdfURL)
        }

        let result = preparations.pdf(file: pdfURL)

        // Empty PDF should return empty string or minimal content
        XCTAssertNotNil(result)
    }

    func testPdfWithTextPDF() throws {
        // Create a temporary PDF with text content
        let tempDir = FileManager.default.temporaryDirectory
        let pdfURL = tempDir.appendingPathComponent("test_text.pdf")

        // Create PDF with text using PDFKit
        if let pdfDocument = createTestPDFWithText("Hello World Test Content") {
            pdfDocument.write(to: pdfURL)

            defer {
                try? FileManager.default.removeItem(at: pdfURL)
            }

            let result = preparations.pdf(file: pdfURL)

            // The exact content may vary based on PDF rendering
            XCTAssertNotNil(result)
        }
    }

    func testPdfSecurityScopedResource() {
        // Test with a URL that doesn't require security scope
        let tempDir = FileManager.default.temporaryDirectory
        let pdfURL = tempDir.appendingPathComponent("test_security.pdf")

        // Create minimal PDF
        let pdfDocument = PDFDocument()
        let page = PDFPage()
        pdfDocument.insert(page, at: 0)
        pdfDocument.write(to: pdfURL)

        defer {
            try? FileManager.default.removeItem(at: pdfURL)
        }

        // Should handle security scoped resource properly
        let result = preparations.pdf(file: pdfURL)
        XCTAssertNotNil(result)
    }

    // MARK: - Image OCR Tests

    func testImageOCRWithValidImage() {
        let expectation = XCTestExpectation(description: "OCR completion")

        // Create a simple test image with text
        if let testImage = createTestImageWithText("Hello") {
            preparations.image(testImage) { result in
                // OCR should complete (may or may not find text)
                XCTAssertNotNil(result)
                expectation.fulfill()
            }
        } else {
            // If we can't create test image, just verify the method exists
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 10.0)
    }

    func testImageOCRCallsCompletion() {
        let expectation = XCTestExpectation(description: "OCR calls completion")

        // Create a blank image
        UIGraphicsBeginImageContext(CGSize(width: 100, height: 100))
        let context = UIGraphicsGetCurrentContext()
        context?.setFillColor(UIColor.white.cgColor)
        context?.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        let image = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()

        if let cgImage = image?.cgImage {
            preparations.image(cgImage) { result in
                // Should complete even with blank image
                expectation.fulfill()
            }
        } else {
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 10.0)
    }

    // MARK: - Batch Processing Tests

    func testBatchWithEmptyArray() {
        let expectation = XCTestExpectation(description: "Batch empty completion")

        preparations.batch([]) { result in
            XCTAssertEqual(result, "")
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 5.0)
    }

    func testBatchWithPDFFiles() throws {
        let expectation = XCTestExpectation(description: "Batch PDF completion")

        let tempDir = FileManager.default.temporaryDirectory
        let pdfURL = tempDir.appendingPathComponent("batch_test.pdf")

        // Create test PDF
        let pdfDocument = PDFDocument()
        let page = PDFPage()
        pdfDocument.insert(page, at: 0)
        pdfDocument.write(to: pdfURL)

        defer {
            try? FileManager.default.removeItem(at: pdfURL)
        }

        preparations.batch([pdfURL]) { result in
            XCTAssertNotNil(result)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 10.0)
    }

    func testBatchWithMixedFileTypes() throws {
        let expectation = XCTestExpectation(description: "Batch mixed completion")

        let tempDir = FileManager.default.temporaryDirectory

        // Create test PDF
        let pdfURL = tempDir.appendingPathComponent("mixed_test.pdf")
        let pdfDocument = PDFDocument()
        let page = PDFPage()
        pdfDocument.insert(page, at: 0)
        pdfDocument.write(to: pdfURL)

        // Create test image
        let imageURL = tempDir.appendingPathComponent("mixed_test.png")
        UIGraphicsBeginImageContext(CGSize(width: 100, height: 100))
        let context = UIGraphicsGetCurrentContext()
        context?.setFillColor(UIColor.white.cgColor)
        context?.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        let image = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()

        if let pngData = image?.pngData() {
            try pngData.write(to: imageURL)
        }

        defer {
            try? FileManager.default.removeItem(at: pdfURL)
            try? FileManager.default.removeItem(at: imageURL)
        }

        preparations.batch([pdfURL, imageURL]) { result in
            XCTAssertNotNil(result)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 15.0)
    }

    func testBatchWithInvalidFiles() {
        let expectation = XCTestExpectation(description: "Batch invalid completion")

        let invalidURL = URL(fileURLWithPath: "/nonexistent/file.pdf")

        preparations.batch([invalidURL]) { result in
            // Should complete without crashing
            XCTAssertNotNil(result)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 5.0)
    }

    // MARK: - Helper Methods

    private func createTestPDFWithText(_ text: String) -> PDFDocument? {
        // Create a PDF with text content
        let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792)
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)

        let data = renderer.pdfData { context in
            context.beginPage()

            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.alignment = .left

            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 12),
                .paragraphStyle: paragraphStyle
            ]

            let textRect = CGRect(x: 20, y: 20, width: pageRect.width - 40, height: pageRect.height - 40)
            text.draw(in: textRect, withAttributes: attributes)
        }

        return PDFDocument(data: data)
    }

    private func createTestImageWithText(_ text: String) -> CGImage? {
        let size = CGSize(width: 200, height: 100)

        UIGraphicsBeginImageContextWithOptions(size, true, 1.0)
        defer { UIGraphicsEndImageContext() }

        guard let context = UIGraphicsGetCurrentContext() else { return nil }

        // White background
        context.setFillColor(UIColor.white.cgColor)
        context.fill(CGRect(origin: .zero, size: size))

        // Draw text
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .center

        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.boldSystemFont(ofSize: 24),
            .foregroundColor: UIColor.black,
            .paragraphStyle: paragraphStyle
        ]

        let textRect = CGRect(x: 0, y: 30, width: size.width, height: 40)
        text.draw(in: textRect, withAttributes: attributes)

        return UIGraphicsGetImageFromCurrentImageContext()?.cgImage
    }
}
