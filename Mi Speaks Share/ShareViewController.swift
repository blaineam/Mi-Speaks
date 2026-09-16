//
//  ShareViewController.swift
//  Mi Speaks Share
//
//  Created by Blaine Miller on 7/17/23.
//

import UIKit
import UniformTypeIdentifiers
import os.log

private let logger = Logger(subsystem: "com.blaineam.Mi-Speaks.Share", category: "ShareExtension")

/// Maximum size in characters for content passed through the share extension.
/// Prevents memory exhaustion from extremely large inputs.
private let maxShareContentLength = 500_000

/// The app group both targets can read and write.
private let appGroup = "group.com.blaineam.Mi-Speaks"

/// Shared PDFs are handed to the app as FILES, queued here by filename and
/// kept in `sharedPDFDirectory` until the app imports them. Keep in step with
/// `SharedPDFInbox` in the app.
private let sharedPDFQueueKey = "Mi-Speaks-PDF-Queue"
private let sharedPDFDirectory = "SharedPDFs"

/// Maximum HTML size in bytes to process through regex-based extraction.
/// Prevents ReDoS from very large or malicious HTML.
private let maxHTMLSize = 1_000_000

/// Collects results from `NSItemProvider` and URLSession completion handlers,
/// which are delivered on arbitrary threads. These were captured `var`s guarded
/// by a serial `DispatchQueue` — the synchronisation was real, but invisible to
/// the compiler, so every mutation tripped Swift 6's concurrency checking.
private final class Collector<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [T] = []
    func append(_ item: T) { lock.withLock { items.append(item) } }
    var all: [T] { lock.withLock { items } }
    var count: Int { lock.withLock { items.count } }
}

@objc(ShareViewController)
class ShareViewController: UIViewController {

    override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override func loadView() {
        let view = UIView()
        view.backgroundColor = .clear
        self.view = view
    }

    override func viewDidLoad() {
        super.viewDidLoad()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        guard let extensionItems = extensionContext?.inputItems as? [NSExtensionItem] else {
            logger.error("No extension items found")
            showErrorAlert(message: "Unable to access shared content. Please try again.")
            return
        }

        let attachments = extensionItems.compactMap { $0.attachments }.flatMap { $0 }

        guard !attachments.isEmpty else {
            logger.error("No attachments found")
            showErrorAlert(message: "No content found to share.")
            return
        }

        logger.info("Processing \(attachments.count) attachments")

        // Use dispatch group to wait for all items to load
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "com.blaineam.Mi-Speaks.ShareProcessing")

        let collectedTexts = Collector<String>()
        let collectedPDFs = Collector<String>()
        let collectedFileURLs = Collector<URL>()
        let collectedWebURLs = Collector<URL>()

        for (index, itemProvider) in attachments.enumerated() {
            // Check what types this attachment conforms to
            let hasText = itemProvider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
            let hasURL = itemProvider.hasItemConformingToTypeIdentifier(UTType.url.identifier)
            let hasPDF = itemProvider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier)
            let hasImage = itemProvider.hasItemConformingToTypeIdentifier(UTType.image.identifier)

            logger.info("Attachment \(index): Text:\(hasText) URL:\(hasURL) PDF:\(hasPDF) Image:\(hasImage)")

            // Priority order: PDF > Image > Plain Text > URL
            if hasPDF {
                group.enter()

                // The FILE, not its text. This used to extract the text here and
                // throw the document away, so a shared PDF arrived without page
                // view, highlighting or chapters — and cut off at 500,000
                // characters. The copy is made inside the callback because the
                // provider's file only exists until it returns.
                itemProvider.loadFileRepresentation(forTypeIdentifier: UTType.pdf.identifier) { url, error in
                    defer { group.leave() }

                    if let error = error {
                        logger.error("Error loading PDF: \(error.localizedDescription)")
                        return
                    }
                    guard let url, let name = Self.copyIntoAppGroup(url) else {
                        logger.error("Could not keep the shared PDF")
                        return
                    }
                    logger.info("Kept shared PDF")
                    collectedPDFs.append(name)
                }
            } else if hasImage {
                group.enter()

                itemProvider.loadItem(forTypeIdentifier: UTType.image.identifier, options: nil) { item, error in
                    defer { group.leave() }

                    if let error = error {
                        logger.error("Error loading image: \(error.localizedDescription)")
                        return
                    }

                    if let url = item as? URL {
                        logger.info("Got image file")
                        queue.sync {
                            collectedFileURLs.append(url)
                        }
                    } else if let data = item as? Data {
                        logger.info("Got image data (\(data.count) bytes)")
                        let tempURL = FileManager.default.temporaryDirectory
                            .appendingPathComponent(UUID().uuidString)
                            .appendingPathExtension("png")
                        do {
                            try data.write(to: tempURL)
                            queue.sync {
                                collectedFileURLs.append(tempURL)
                            }
                        } catch {
                            logger.error("Failed to save image data: \(error.localizedDescription)")
                        }
                    }
                }
            } else if hasText {
                group.enter()

                itemProvider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, error in
                    defer { group.leave() }

                    if let error = error {
                        logger.error("Error loading text: \(error.localizedDescription)")
                        return
                    }

                    var extractedText: String? = nil

                    if let string = item as? String {
                        extractedText = string
                    } else if let data = item as? Data {
                        extractedText = String(data: data, encoding: .utf8)
                    } else if let url = item as? URL {
                        if url.isFileURL {
                            extractedText = try? String(contentsOf: url, encoding: .utf8)
                        }
                    }

                    if let text = extractedText, !text.isEmpty {
                        logger.info("Extracted text (\(text.count) chars)")
                        queue.sync {
                            collectedTexts.append(text)
                        }
                    }
                }
            } else if hasURL {
                group.enter()

                itemProvider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, error in
                    defer { group.leave() }

                    if let error = error {
                        logger.error("Error loading URL: \(error.localizedDescription)")
                        return
                    }

                    if let url = item as? URL {
                        logger.info("Got URL")
                        queue.sync {
                            collectedWebURLs.append(url)
                        }
                    }
                }
            }
        }

        // Wait for all items to load, then process
        group.notify(queue: .main) {
            logger.info("All items loaded - Texts:\(collectedTexts.count) Files:\(collectedFileURLs.count) URLs:\(collectedWebURLs.count)")

            self.processLoadedContent(
                texts: collectedTexts.all,
                fileURLs: collectedFileURLs.all,
                webURLs: collectedWebURLs.all,
                pdfs: collectedPDFs.all
            )
        }
    }

    /// Copy a shared file into the app group, returning its new filename.
    nonisolated static func copyIntoAppGroup(_ source: URL) -> String? {
        guard let container = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup)
        else { return nil }
        let folder = container.appendingPathComponent(sharedPDFDirectory, isDirectory: true)
        let name = UUID().uuidString + ".pdf"
        let didAccess = source.startAccessingSecurityScopedResource()
        defer { if didAccess { source.stopAccessingSecurityScopedResource() } }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(name))
            return name
        } catch {
            logger.error("Copying the shared PDF failed: \(error.localizedDescription)")
            return nil
        }
    }

    /// Keep downloaded PDF bytes in the app group, returning the filename.
    nonisolated static func writeIntoAppGroup(_ data: Data) -> String? {
        guard let container = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup)
        else { return nil }
        let folder = container.appendingPathComponent(sharedPDFDirectory, isDirectory: true)
        let name = UUID().uuidString + ".pdf"
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appendingPathComponent(name), options: .atomic)
            return name
        } catch {
            logger.error("Saving the downloaded PDF failed: \(error.localizedDescription)")
            return nil
        }
    }

    /// A PDF by its declared type or, failing that, by its signature.
    nonisolated static func isPDF(data: Data, response: URLResponse?) -> Bool {
        if response?.mimeType?.lowercased() == "application/pdf" { return true }
        return data.prefix(5) == Data("%PDF-".utf8)
    }

    /// Tell the app which shared PDFs are waiting.
    func enqueuePDFs(_ names: [String]) -> Bool {
        guard let defaults = UserDefaults(suiteName: appGroup) else { return false }
        var queue = defaults.stringArray(forKey: sharedPDFQueueKey) ?? []
        queue.append(contentsOf: names)
        defaults.set(queue, forKey: sharedPDFQueueKey)
        return true
    }

    func processLoadedContent(texts: [String], fileURLs: [URL], webURLs: [URL], pdfs: [String]) {
        if !pdfs.isEmpty, !enqueuePDFs(pdfs) {
            showErrorAlert(message: "Unable to save. Please restart Mi Speaks and try again.")
            return
        }
        // Apps sharing a PDF often attach its web address as well. Fetching
        // that "page" found a PDF, failed to decode it as text, and saved the
        // error message as a second document — which then opened instead of
        // the PDF. The address is the same document; it isn't fetched.
        let webURLs = pdfs.isEmpty ? webURLs : []
        if !texts.isEmpty {
            let combinedText = texts.joined(separator: "\n\n")
            saveToAppGroup(text: combinedText)
        } else if !fileURLs.isEmpty {
            Preparations().batch(fileURLs) { text in
                Task { @MainActor in self.saveToAppGroup(text: text) }
            }
        } else if !webURLs.isEmpty {
            fetchWebContent(from: webURLs) { combinedText, fetchedPDFs in
                if !fetchedPDFs.isEmpty, !self.enqueuePDFs(fetchedPDFs) {
                    self.showErrorAlert(message: "Unable to save. Please restart Mi Speaks and try again.")
                } else if !combinedText.isEmpty {
                    self.saveToAppGroup(text: combinedText)
                } else if !fetchedPDFs.isEmpty {
                    self.showCompletionAlert()
                } else {
                    self.showErrorAlert(message: "Couldn't read that page.")
                }
            }
        } else if !pdfs.isEmpty {
            showCompletionAlert()
        } else {
            showErrorAlert(message: "This type of content isn't supported yet.")
        }
    }

    func saveToAppGroup(text: String) {
        guard !text.isEmpty else {
            showErrorAlert(message: "Unable to extract text from this content.")
            return
        }

        guard let defaults = UserDefaults(suiteName: "group.com.blaineam.Mi-Speaks") else {
            showErrorAlert(message: "Unable to save. Please restart Mi Speaks and try again.")
            return
        }

        // Enforce size limit to prevent memory exhaustion in the main app
        let truncatedText: String
        if text.count > maxShareContentLength {
            truncatedText = String(text.prefix(maxShareContentLength))
            logger.warning("Content truncated from \(text.count) to \(maxShareContentLength) chars")
        } else {
            truncatedText = text
        }

        logger.info("Saving \(truncatedText.count) chars to app group")

        var queue = defaults.stringArray(forKey: "Mi-Speaks-Speech-Queue") ?? []
        queue.append(truncatedText)
        defaults.set(queue, forKey: "Mi-Speaks-Speech-Queue")
        defaults.synchronize()

        if let savedQueue = defaults.stringArray(forKey: "Mi-Speaks-Speech-Queue"), !savedQueue.isEmpty {
            showCompletionAlert()
        } else {
            showErrorAlert(message: "Unable to save content. Please try again.")
        }
    }

    /// Fetch shared web pages. Text comes back joined; a link that turns out
    /// to be a PDF is kept as a PDF (its inbox filename). A page that fails
    /// contributes NOTHING — failure messages used to be returned as if they
    /// were the page, and were saved and read aloud as a document.
    func fetchWebContent(from urls: [URL], completion: @escaping (String, [String]) -> Void) {
        let fetchedTexts = Collector<String>()
        let fetchedPDFs = Collector<String>()
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "com.blaineam.Mi-Speaks.WebFetch")

        for url in urls {
            // Only allow http/https schemes for web fetching — prevent file:// and custom scheme SSRF
            guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
                logger.warning("Rejected non-HTTP URL scheme")
                continue
            }

            group.enter()

            var request = URLRequest(url: url)
            request.timeoutInterval = 15

            let task = URLSession.shared.dataTask(with: request) { data, response, error in
                defer { group.leave() }

                if let error = error {
                    logger.error("Error fetching URL: \(error.localizedDescription)")
                    return
                }

                guard let data = data else { return }

                if Self.isPDF(data: data, response: response) {
                    if let name = Self.writeIntoAppGroup(data) {
                        logger.info("Shared link was a PDF; kept it")
                        fetchedPDFs.append(name)
                    }
                    return
                }

                // Enforce size limit to prevent ReDoS on very large HTML
                let safeData: Data
                if data.count > maxHTMLSize {
                    safeData = data.prefix(maxHTMLSize)
                    logger.warning("HTML truncated from \(data.count) to \(maxHTMLSize) bytes")
                } else {
                    safeData = data
                }

                guard let htmlString = String(data: safeData, encoding: .utf8) else {
                    logger.error("Could not decode page as text")
                    return
                }

                let extractedText = self.extractTextFromHTML(htmlString)
                logger.info("Extracted \(extractedText.count) chars from HTML")
                guard !extractedText.isEmpty else { return }
                queue.sync {
                    fetchedTexts.append(extractedText)
                }
            }
            task.resume()
        }

        group.notify(queue: .main) {
            let combinedText = fetchedTexts.all.joined(separator: "\n\n---\n\n")
            completion(combinedText, fetchedPDFs.all)
        }
    }

    nonisolated func decodeNumericHTMLEntities(_ text: String) -> String {
        var result = text

        // Decode decimal entities like &#8217;
        let decimalPattern = "&#(\\d+);"
        if let regex = try? NSRegularExpression(pattern: decimalPattern, options: []) {
            let nsString = result as NSString
            let matches = regex.matches(in: result, options: [], range: NSRange(location: 0, length: nsString.length))

            for match in matches.reversed() {
                if let numberRange = Range(match.range(at: 1), in: result),
                   let number = Int(result[numberRange]),
                   let scalar = UnicodeScalar(number) {
                    let character = String(scalar)
                    let fullRange = Range(match.range, in: result)!
                    result.replaceSubrange(fullRange, with: character)
                }
            }
        }

        // Decode hexadecimal entities like &#x2019;
        let hexPattern = "&#x([0-9A-Fa-f]+);"
        if let regex = try? NSRegularExpression(pattern: hexPattern, options: []) {
            let nsString = result as NSString
            let matches = regex.matches(in: result, options: [], range: NSRange(location: 0, length: nsString.length))

            for match in matches.reversed() {
                if let hexRange = Range(match.range(at: 1), in: result),
                   let number = Int(result[hexRange], radix: 16),
                   let scalar = UnicodeScalar(number) {
                    let character = String(scalar)
                    let fullRange = Range(match.range, in: result)!
                    result.replaceSubrange(fullRange, with: character)
                }
            }
        }

        return result
    }

    // Pure string processing, called from the URLSession completion.
    nonisolated func extractTextFromHTML(_ html: String) -> String {
        var text = html

        // Extract title from <title> tag BEFORE decoding entities
        var title = ""
        if let titleRange = text.range(of: "<title[^>]*>([\\s\\S]*?)</title>", options: .regularExpression) {
            let titleTag = String(text[titleRange])
            var titleText = titleTag.replacingOccurrences(of: "<title[^>]*>", with: "", options: .regularExpression)
                .replacingOccurrences(of: "</title>", with: "", options: .regularExpression)
            titleText = decodeNumericHTMLEntities(titleText)
            titleText = decodeNamedHTMLEntities(titleText)
            title = titleText.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Try to find main content area
        let contentPatterns = [
            "<article[^>]*>([\\s\\S]*?)</article>",
            "<main[^>]*>([\\s\\S]*?)</main>",
            "<div[^>]*(?:class|id)=[\"'][^\"']*(?:content|article|post|entry|main)[^\"']*[\"'][^>]*>([\\s\\S]*?)</div>"
        ]

        var mainContent = text
        for pattern in contentPatterns {
            if let range = text.range(of: pattern, options: .regularExpression) {
                mainContent = String(text[range])
                break
            }
        }

        text = mainContent

        // Remove unwanted sections
        text = text.replacingOccurrences(of: "<script[^>]*>[\\s\\S]*?</script>", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "<style[^>]*>[\\s\\S]*?</style>", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "<nav[^>]*>[\\s\\S]*?</nav>", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "<header[^>]*>[\\s\\S]*?</header>", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "<footer[^>]*>[\\s\\S]*?</footer>", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "<aside[^>]*>[\\s\\S]*?</aside>", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "<form[^>]*>[\\s\\S]*?</form>", with: "", options: .regularExpression)

        // Remove common ad/social containers
        text = text.replacingOccurrences(of: "<div[^>]*(?:class|id)=[\"'][^\"']*(?:ad|advertisement|social|share|comment)[^\"']*[\"'][^>]*>[\\s\\S]*?</div>", with: "", options: .regularExpression)

        // Convert semantic tags to readable text with spacing
        text = text.replacingOccurrences(of: "</p>", with: "\n\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "</h[1-6]>", with: "\n\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "</li>", with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "</div>", with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "</blockquote>", with: "\n\n", options: .regularExpression)

        // Remove all remaining HTML tags
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)

        // Decode entities
        text = decodeNumericHTMLEntities(text)
        text = decodeNamedHTMLEntities(text)

        // Remove CSS class fragments that leaked through
        text = text.replacingOccurrences(of: "\\[data-[^\\]]+\\][^\\s]*", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\[&>[^\\]]+\\][^\\s]*", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\[[^\\]]*slot[^\\]]*\\][^\\s]*", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: ":-[a-z0-9\\-]+", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: ":[a-z]+\\-\\[[^\\]]+\\]", with: "", options: .regularExpression)

        // Clean up whitespace
        text = text.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\n\\s*\\n\\s*\\n+", with: "\n\n", options: .regularExpression)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // Add title at the beginning if found
        if !title.isEmpty && !text.hasPrefix(title) {
            text = "\(title)\n\n\(text)"
        }

        return text
    }

    nonisolated func decodeNamedHTMLEntities(_ text: String) -> String {
        var result = text

        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&apos;", "'"),
            ("&mdash;", "—"), ("&ndash;", "–"), ("&rsquo;", "'"),
            ("&lsquo;", "'"), ("&rdquo;", "\""), ("&ldquo;", "\""),
            ("&hellip;", "…"), ("&bull;", "•"), ("&copy;", "©"),
            ("&reg;", "®"), ("&trade;", "™"), ("&euro;", "€"),
            ("&pound;", "£"), ("&yen;", "¥"), ("&cent;", "¢"),
            ("&sect;", "§"), ("&para;", "¶"), ("&dagger;", "†"),
            ("&Dagger;", "‡"), ("&permil;", "‰"), ("&lsaquo;", "‹"),
            ("&rsaquo;", "›"), ("&spades;", "♠"), ("&clubs;", "♣"),
            ("&hearts;", "♥"), ("&diams;", "♦")
        ]

        for (entity, replacement) in entities {
            result = result.replacingOccurrences(of: entity, with: replacement)
        }

        return result
    }

    func showCompletionAlert() {
        DispatchQueue.main.async {
            let alertController = UIAlertController(
                title: "Saved to Mi Speaks",
                message: "Open Mi Speaks to view your content.",
                preferredStyle: .alert
            )

            self.present(alertController, animated: true) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    alertController.dismiss(animated: true) {
                        self.completeRequest()
                    }
                }
            }
        }
    }

    func showErrorAlert(message: String) {
        DispatchQueue.main.async {
            let alertController = UIAlertController(
                title: "Error",
                message: message,
                preferredStyle: .alert
            )
            alertController.addAction(UIAlertAction(title: "OK", style: .default, handler: { _ in
                self.completeRequest()
            }))

            self.present(alertController, animated: true, completion: nil)
        }
    }

    func completeRequest() {
        extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
    }
}
