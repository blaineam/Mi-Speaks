//
//  ShareViewControllerTests.swift
//  Mi SpeaksTests
//
//  The share extension's view controller, driven the way the system drives
//  it: a fake NSExtensionContext holding NSItemProviders, then
//  viewWillAppear. Driving the real share sheet means automating another
//  app, which XCUITest can't do reliably, so this is where its flow is tested.
//
//  ShareViewController.swift is compiled into this test target (as
//  ShareContent.swift already is). Alerts are captured instead of presented,
//  and web fetches are answered by a stub URLProtocol — nothing touches the
//  network. Whatever the extension queues in the App Group is put back as it
//  was after each test.
//

import PDFKit
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Mi_Speaks

private final class FakeExtensionContext: NSExtensionContext {
    var items: [Any] = []
    private(set) var completed = 0

    override var inputItems: [Any] { items }

    override func completeRequest(returningItems items: [Any]?, completionHandler: ((Bool) -> Void)? = nil) {
        completed += 1
        completionHandler?(true)
    }
}

/// Captures alerts instead of presenting them, and completes the way the user
/// (or the auto-dismiss timer) would.
private final class TestableShareViewController: ShareViewController {
    let context = FakeExtensionContext()
    var alerts: [UIAlertController] = []
    var onAlert: ((UIAlertController) -> Void)?

    override var extensionContext: NSExtensionContext? { context }

    override func present(_ viewController: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        guard let alert = viewController as? UIAlertController else { return }
        alerts.append(alert)
        onAlert?(alert)
    }
}

/// Serves canned responses to URLSession.shared for the web-fetch path.
private final class StubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var responses: [String: (mime: String, body: Data)] = [:]

    override class func canInit(with request: URLRequest) -> Bool {
        request.url.map { responses[$0.absoluteString] != nil } ?? false
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let stub = Self.responses[url.absoluteString] else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let response = HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": stub.mime]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: stub.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor
final class ShareViewControllerTests: XCTestCase {

    private let textQueueKey = "Mi-Speaks-Speech-Queue"
    private var defaults: UserDefaults!
    private var savedTextQueue: Any?
    private var savedPDFQueue: Any?
    private var container: URL!

    override func setUp() async throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: ShareContent.appGroup))
        savedTextQueue = defaults.object(forKey: textQueueKey)
        savedPDFQueue = defaults.object(forKey: ShareContent.sharedPDFQueueKey)
        defaults.removeObject(forKey: textQueueKey)
        defaults.removeObject(forKey: ShareContent.sharedPDFQueueKey)
        URLProtocol.registerClass(StubURLProtocol.self)
        // The unit suite runs unsigned, where the App Group has no container;
        // the extension's inbox goes to a temp folder instead.
        container = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShareViewControllerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        ShareContent.containerOverride = container
    }

    override func tearDown() async throws {
        URLProtocol.unregisterClass(StubURLProtocol.self)
        StubURLProtocol.responses = [:]
        ShareContent.containerOverride = nil
        try? FileManager.default.removeItem(at: container)
        restore(savedTextQueue, forKey: textQueueKey)
        restore(savedPDFQueue, forKey: ShareContent.sharedPDFQueueKey)
    }

    private func restore(_ value: Any?, forKey key: String) {
        if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    // MARK: - Helpers

    private func controller(sharing providers: [NSItemProvider]?) -> TestableShareViewController {
        let controller = TestableShareViewController()
        if let providers {
            let item = NSExtensionItem()
            item.attachments = providers
            controller.context.items = [item]
        }
        controller.loadViewIfNeeded()
        return controller
    }

    /// Run the share and wait for its first alert.
    @discardableResult
    private func share(_ controller: TestableShareViewController, timeout: TimeInterval = 10) -> UIAlertController? {
        let shown = expectation(description: "an alert")
        controller.onAlert = { _ in shown.fulfill() }
        controller.viewWillAppear(false)
        wait(for: [shown], timeout: timeout)
        return controller.alerts.first
    }

    private var queuedTexts: [String] { defaults.stringArray(forKey: textQueueKey) ?? [] }

    private func samplePDF(text: String) -> Data {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400))
        return renderer.pdfData { context in
            context.beginPage()
            (text as NSString).draw(at: CGPoint(x: 20, y: 20), withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
        }
    }

    // MARK: - Text

    func testSharedTextIsQueuedForTheApp() throws {
        let provider = NSItemProvider(item: "A shared paragraph to read aloud." as NSString,
                                      typeIdentifier: UTType.plainText.identifier)
        let alert = try XCTUnwrap(share(controller(sharing: [provider])))
        XCTAssertEqual(alert.title, "Saved to Mi Speaks")
        XCTAssertEqual(queuedTexts, ["A shared paragraph to read aloud."])
    }

    func testSeveralTextsAreCombinedIntoOneSpeech() throws {
        let first = NSItemProvider(item: "First part." as NSString, typeIdentifier: UTType.plainText.identifier)
        let second = NSItemProvider(item: "Second part." as NSString, typeIdentifier: UTType.plainText.identifier)
        _ = try XCTUnwrap(share(controller(sharing: [first, second])))
        XCTAssertEqual(queuedTexts.count, 1, "one share is one speech")
        XCTAssertTrue(queuedTexts[0].contains("First part."))
        XCTAssertTrue(queuedTexts[0].contains("Second part."))
    }

    func testTextDeliveredAsDataIsDecoded() throws {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.plainText.identifier, visibility: .all) { done in
            done(Data("Bytes of text.".utf8), nil)
            return nil
        }
        _ = try XCTUnwrap(share(controller(sharing: [provider])))
        XCTAssertEqual(queuedTexts, ["Bytes of text."])
    }

    func testANewShareAppendsToWhatIsAlreadyWaiting() throws {
        defaults.set(["Earlier share."], forKey: textQueueKey)
        let provider = NSItemProvider(item: "Later share." as NSString, typeIdentifier: UTType.plainText.identifier)
        _ = try XCTUnwrap(share(controller(sharing: [provider])))
        XCTAssertEqual(queuedTexts, ["Earlier share.", "Later share."], "nothing waiting is lost")
    }

    func testOverlongTextIsCappedAtHalfAMillionCharacters() throws {
        let long = String(repeating: "a", count: 500_010)
        let provider = NSItemProvider(item: long as NSString, typeIdentifier: UTType.plainText.identifier)
        _ = try XCTUnwrap(share(controller(sharing: [provider])))
        XCTAssertEqual(queuedTexts.first?.count, 500_000)
    }

    // MARK: - Failures

    func testNoInputItemsShowsAnError() throws {
        let controller = TestableShareViewController()
        controller.loadViewIfNeeded()
        controller.context.items = ["not an extension item"]
        let alert = try XCTUnwrap(share(controller))
        XCTAssertEqual(alert.title, "Error")
        XCTAssertEqual(alert.message, "Unable to access shared content. Please try again.")
        XCTAssertTrue(queuedTexts.isEmpty)
    }

    func testAnItemWithNoAttachmentsShowsAnError() throws {
        let alert = try XCTUnwrap(share(controller(sharing: [])))
        XCTAssertEqual(alert.message, "No content found to share.")
    }

    func testAnUnsupportedTypeIsRefused() throws {
        let provider = NSItemProvider(item: Data([1, 2, 3]) as NSData, typeIdentifier: UTType.audio.identifier)
        let alert = try XCTUnwrap(share(controller(sharing: [provider])))
        XCTAssertEqual(alert.message, "This type of content isn't supported yet.")
        XCTAssertTrue(queuedTexts.isEmpty)
    }

    func testEmptyTextIsRefused() throws {
        let controller = controller(sharing: nil)
        let shown = expectation(description: "error")
        controller.onAlert = { _ in shown.fulfill() }
        controller.saveToAppGroup(text: "")
        wait(for: [shown], timeout: 5)
        XCTAssertEqual(controller.alerts.first?.message, "Unable to extract text from this content.")
    }

    func testTheErrorAlertsOKFinishesTheRequest() throws {
        let alert = try XCTUnwrap(share(controller(sharing: [])))
        XCTAssertEqual(alert.actions.map(\.title), ["OK"])
    }

    func testCompleteRequestTellsTheHost() {
        let controller = controller(sharing: nil)
        controller.completeRequest()
        XCTAssertEqual(controller.context.completed, 1)
    }

    // MARK: - PDFs and files

    func testASharedPDFIsKeptAsAFileNotText() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("share-\(UUID().uuidString).pdf")
        try samplePDF(text: "Shared book page").write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let provider = try XCTUnwrap(NSItemProvider(contentsOf: url))
        let alert = try XCTUnwrap(share(controller(sharing: [provider])))
        XCTAssertEqual(alert.title, "Saved to Mi Speaks")
        let queued = defaults.stringArray(forKey: ShareContent.sharedPDFQueueKey) ?? []
        XCTAssertEqual(queued.count, 1, "the PDF waits in the inbox for the app")
        XCTAssertTrue(queued[0].hasSuffix(".pdf"))
        XCTAssertTrue(queuedTexts.isEmpty, "its text is not extracted here")
    }

    /// A file the host hands over as a URL (not as a PDF item) is read through
    /// Preparations — PDF text here — and queued as text.
    func testAFileURLIsImportedThroughPreparations() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("share-\(UUID().uuidString).pdf")
        try samplePDF(text: "Text from a file.").write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let controller = controller(sharing: nil)
        let shown = expectation(description: "saved")
        controller.onAlert = { _ in shown.fulfill() }
        controller.processLoadedContent(texts: [], fileURLs: [url], webURLs: [], pdfs: [])
        wait(for: [shown], timeout: 10)
        XCTAssertEqual(controller.alerts.first?.title, "Saved to Mi Speaks")
        XCTAssertEqual(queuedTexts.count, 1)
        XCTAssertTrue(queuedTexts.first?.contains("Text from a file.") == true, queuedTexts.description)
    }

    func testPDFsOnlyIsASuccess() throws {
        let controller = controller(sharing: nil)
        let shown = expectation(description: "saved")
        controller.onAlert = { _ in shown.fulfill() }
        controller.processLoadedContent(texts: [], fileURLs: [], webURLs: [], pdfs: ["already-there.pdf"])
        wait(for: [shown], timeout: 5)
        XCTAssertEqual(controller.alerts.first?.title, "Saved to Mi Speaks")
        XCTAssertEqual(defaults.stringArray(forKey: ShareContent.sharedPDFQueueKey), ["already-there.pdf"])
    }

    // MARK: - Web pages

    func testASharedWebPageIsFetchedAndItsTextQueued() throws {
        let page = "https://example.invalid/article"
        StubURLProtocol.responses[page] = (
            "text/html",
            Data("<html><head><title>T</title><script>x()</script></head><body><p>Readable page text.</p></body></html>".utf8)
        )
        let provider = NSItemProvider(item: URL(string: page)! as NSURL, typeIdentifier: UTType.url.identifier)
        let alert = try XCTUnwrap(share(controller(sharing: [provider])))
        XCTAssertEqual(alert.title, "Saved to Mi Speaks")
        XCTAssertEqual(queuedTexts.count, 1)
        XCTAssertTrue(queuedTexts[0].contains("Readable page text."), queuedTexts[0])
        XCTAssertFalse(queuedTexts[0].contains("x()"), "scripts are not read aloud")
    }

    func testALinkThatIsAPDFIsKeptAsAPDF() throws {
        let link = "https://example.invalid/book.pdf"
        StubURLProtocol.responses[link] = ("application/pdf", samplePDF(text: "Linked PDF"))
        let provider = NSItemProvider(item: URL(string: link)! as NSURL, typeIdentifier: UTType.url.identifier)
        let alert = try XCTUnwrap(share(controller(sharing: [provider])))
        XCTAssertEqual(alert.title, "Saved to Mi Speaks")
        XCTAssertEqual((defaults.stringArray(forKey: ShareContent.sharedPDFQueueKey) ?? []).count, 1)
        XCTAssertTrue(queuedTexts.isEmpty)
    }

    func testAPageWithNoReadableTextIsAnError() throws {
        let page = "https://example.invalid/empty"
        StubURLProtocol.responses[page] = ("text/html", Data("<html><body><script>only()</script></body></html>".utf8))
        let provider = NSItemProvider(item: URL(string: page)! as NSURL, typeIdentifier: UTType.url.identifier)
        let alert = try XCTUnwrap(share(controller(sharing: [provider])))
        XCTAssertEqual(alert.message, "Couldn't read that page.")
        XCTAssertTrue(queuedTexts.isEmpty, "a failure is never saved as a document")
    }

    func testNonWebSchemesAreNeverFetched() {
        let controller = controller(sharing: nil)
        let done = expectation(description: "fetched")
        controller.fetchWebContent(from: [URL(string: "file:///etc/hosts")!, URL(string: "ftp://example.invalid/x")!]) { text, pdfs in
            XCTAssertEqual(text, "")
            XCTAssertEqual(pdfs, [])
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }
}
