//
//  ShareContentTests.swift
//  Mi SpeaksTests
//
//  The share extension's logic (Mi Speaks Share/ShareContent.swift, compiled
//  into this bundle as well as the extension): which shared items are acted
//  on, PDF sniffing, web-page text extraction and entity decoding, and the
//  hand-off of shared PDFs to the app's SharedPDFInbox.
//

import XCTest
@testable import Mi_Speaks

final class ShareContentTests: XCTestCase {

    private var container: URL!

    override func setUpWithError() throws {
        container = FileManager.default.temporaryDirectory
            .appendingPathComponent("share-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: container)
    }

    // MARK: What gets acted on

    func testTextWinsAndIsJoinedWithBlankLines() {
        let action = ShareContent.action(
            texts: ["First.", "Second."],
            fileURLs: [URL(fileURLWithPath: "/tmp/a.png")],
            webURLs: [URL(string: "https://example.com")!],
            pdfs: []
        )
        XCTAssertEqual(action, .saveText("First.\n\nSecond."))
    }

    func testFilesWinOverWebAddresses() {
        let file = URL(fileURLWithPath: "/tmp/photo.png")
        XCTAssertEqual(
            ShareContent.action(texts: [], fileURLs: [file], webURLs: [URL(string: "https://example.com")!], pdfs: []),
            .importFiles([file])
        )
    }

    func testAWebAddressAloneIsFetched() {
        let url = URL(string: "https://example.com/article")!
        XCTAssertEqual(ShareContent.action(texts: [], fileURLs: [], webURLs: [url], pdfs: []), .fetch([url]))
    }

    func testAPDFsOwnWebAddressIsNeverFetched() {
        // Apps share a PDF with its address attached; fetching it once saved an
        // error page as a second document that opened instead of the book.
        let action = ShareContent.action(
            texts: [], fileURLs: [], webURLs: [URL(string: "https://example.com/book.pdf")!], pdfs: ["X.pdf"]
        )
        XCTAssertEqual(action, .pdfsOnly)
    }

    func testNothingUsableIsUnsupported() {
        XCTAssertEqual(ShareContent.action(texts: [], fileURLs: [], webURLs: [], pdfs: []), .unsupported)
    }

    // MARK: PDF sniffing

    func testIsPDFBySignatureOrDeclaredType() {
        let pdfBytes = Data("%PDF-1.7\n%âãÏÓ\n".utf8)
        let html = Data("<!doctype html><title>Hi</title>".utf8)
        let pdfResponse = HTTPURLResponse(url: URL(string: "https://e.com/x")!, mimeType: "application/PDF",
                                          expectedContentLength: 0, textEncodingName: nil)
        let htmlResponse = HTTPURLResponse(url: URL(string: "https://e.com/x.pdf")!, mimeType: "text/html",
                                           expectedContentLength: 0, textEncodingName: nil)

        XCTAssertTrue(ShareContent.isPDF(data: pdfBytes, response: nil), "magic bytes")
        XCTAssertTrue(ShareContent.isPDF(data: html, response: pdfResponse), "declared type, any case")
        XCTAssertTrue(ShareContent.isPDF(data: pdfBytes, response: htmlResponse), "a mislabelled PDF is still a PDF")
        XCTAssertFalse(ShareContent.isPDF(data: html, response: htmlResponse),
                       "a page whose URL ends in .pdf but serves HTML is not a PDF")
        XCTAssertFalse(ShareContent.isPDF(data: Data("%PD".utf8), response: nil))
        XCTAssertFalse(ShareContent.isPDF(data: Data(), response: nil))
    }

    // MARK: Entities

    func testNumericEntitiesDecode() {
        XCTAssertEqual(ShareContent.decodeNumericHTMLEntities("It&#8217;s &#x27;here&#x27; &#38; &#X41;"),
                       "It\u{2019}s 'here' & &#X41;", "decimal and lower-case-x hex; &#X is not an entity here")
        XCTAssertEqual(ShareContent.decodeNumericHTMLEntities("&#128512;"), "😀")
        XCTAssertEqual(ShareContent.decodeNumericHTMLEntities("bad &#55296; &#99999999999999999999; ok"),
                       "bad &#55296; &#99999999999999999999; ok", "invalid scalars are left alone, not crashed on")
    }

    func testNamedEntitiesDecode() {
        XCTAssertEqual(ShareContent.decodeNamedHTMLEntities("Fish&nbsp;&amp;&nbsp;Chips &mdash; &lt;b&gt; &hellip;&copy;"),
                       "Fish & Chips — <b> …©")
        XCTAssertEqual(ShareContent.decodeNamedHTMLEntities("&quot;quoted&quot; &rsquo;"), "\"quoted\" '")
        XCTAssertEqual(ShareContent.decodeNamedHTMLEntities("&unknown;"), "&unknown;")
    }

    // MARK: Web page → readable text

    func testExtractTextKeepsTheArticleAndDropsTheChrome() {
        let html = """
        <html><head><title>Tides &amp; Times</title>
        <style>.x { color: red }</style><script>var tracking = 1;</script></head>
        <body>
          <nav>Home | About | Subscribe</nav>
          <header>Site banner</header>
          <article>
            <h1>The Lighthouse</h1>
            <p>The keeper woke early.<br>The light was still on.</p>
            <script>alert('nope')</script>
            <p>It&#8217;s a long climb &mdash; ninety-eight steps.</p>
            <ul><li>Wind west</li><li>Visibility good</li></ul>
          </article>
          <footer>© Somebody</footer>
        </body></html>
        """
        let text = ShareContent.extractTextFromHTML(html)

        XCTAssertTrue(text.hasPrefix("Tides & Times\n\n"), "the page title leads: \(text)")
        XCTAssertTrue(text.contains("The Lighthouse"))
        XCTAssertTrue(text.contains("The keeper woke early.\nThe light was still on."))
        XCTAssertTrue(text.contains("It\u{2019}s a long climb — ninety-eight steps."))
        XCTAssertTrue(text.contains("Wind west\nVisibility good"))
        for chrome in ["Subscribe", "Site banner", "Somebody", "tracking", "alert", "color: red", "<", ">"] {
            XCTAssertFalse(text.contains(chrome), "\"\(chrome)\" leaked into: \(text)")
        }
        XCTAssertFalse(text.contains("\n\n\n"), "runs of blank lines collapse")
    }

    func testExtractTextFallsBackToTheWholePageWithoutAContentArea() {
        let text = ShareContent.extractTextFromHTML("<body><p>Just a paragraph.</p><p>And another.</p></body>")
        XCTAssertEqual(text, "Just a paragraph.\n\nAnd another.")
    }

    func testExtractTextDoesNotRepeatATitleTheBodyAlreadyStartsWith() {
        let text = ShareContent.extractTextFromHTML("<title>Notes</title><main><p>Notes</p><p>Body.</p></main>")
        XCTAssertEqual(text, "Notes\n\nBody.")
    }

    func testExtractTextOfAnEmptyPageIsEmpty() {
        XCTAssertEqual(ShareContent.extractTextFromHTML("<html><script>x()</script></html>"), "")
    }

    // MARK: Hand-off to the app's SharedPDFInbox

    func testACopiedPDFIsTakenByTheAppsInbox() throws {
        let source = container.appendingPathComponent("Shared Book.pdf")
        try Data("%PDF-1.4 book".utf8).write(to: source)

        let name = try XCTUnwrap(ShareContent.copyIntoAppGroup(source, container: container))
        XCTAssertTrue(name.hasSuffix(".pdf"))
        XCTAssertEqual(name, (name as NSString).lastPathComponent, "a bare file name, never a path")

        let suite = "share-handoff-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set([name], forKey: ShareContent.sharedPDFQueueKey)

        let inbox = container.appendingPathComponent(ShareContent.sharedPDFDirectory, isDirectory: true)
        let taken = SharedPDFInbox.take(defaults: defaults, from: inbox)
        XCTAssertEqual(taken.map(\.lastPathComponent), [name])
        XCTAssertEqual(try Data(contentsOf: try XCTUnwrap(taken.first)), Data("%PDF-1.4 book".utf8))
    }

    func testDownloadedPDFBytesAreKeptUnderAFreshName() throws {
        let bytes = Data("%PDF-1.7 downloaded".utf8)
        let first = try XCTUnwrap(ShareContent.writeIntoAppGroup(bytes, container: container))
        let second = try XCTUnwrap(ShareContent.writeIntoAppGroup(bytes, container: container))
        XCTAssertNotEqual(first, second, "two shares never overwrite each other")

        let folder = container.appendingPathComponent(ShareContent.sharedPDFDirectory)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(first)), bytes)
    }

    func testWithoutAContainerNothingIsKept() {
        XCTAssertNil(ShareContent.writeIntoAppGroup(Data("%PDF-".utf8), container: nil))
        XCTAssertNil(ShareContent.copyIntoAppGroup(container.appendingPathComponent("x.pdf"), container: nil))
    }

    func testAMissingSourceFileIsNotQueued() {
        XCTAssertNil(ShareContent.copyIntoAppGroup(container.appendingPathComponent("gone.pdf"), container: container))
    }

    func testTheExtensionAndTheAppAgreeOnTheHandOffNames() {
        XCTAssertEqual(ShareContent.sharedPDFQueueKey, SharedPDFInbox.queueKey)
        XCTAssertEqual(ShareContent.sharedPDFDirectory, SharedPDFInbox.directoryName)
        XCTAssertEqual(ShareContent.appGroup, SharedPDFInbox.appGroup)
    }
}
