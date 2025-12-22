//
//  ShareViewController.swift
//  Mi Speaks Share
//
//  Created by Blaine Miller on 7/17/23.
//

import UIKit
import UniformTypeIdentifiers

// Log when extension binary loads - this happens BEFORE class init
@_cdecl("ShareExtensionLoaded")
public func ShareExtensionLoaded() {
    NSLog("🔵🔵🔵 MI-SPEAKS-SHARE: BINARY LOADED 🔵🔵🔵")
}

@objc(ShareViewController)
class ShareViewController: UIViewController {

    // Log when class is initialized
    override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        NSLog("🔵🔵🔵 MI-SPEAKS-SHARE: init(nibName:bundle:) 🔵🔵🔵")
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
        NSLog("🔵🔵🔵 MI-SPEAKS-SHARE: init completed 🔵🔵🔵")
    }

    required init?(coder: NSCoder) {
        NSLog("🔵🔵🔵 MI-SPEAKS-SHARE: init(coder:) 🔵🔵🔵")
        super.init(coder: coder)
        NSLog("🔵🔵🔵 MI-SPEAKS-SHARE: init(coder:) completed 🔵🔵🔵")
    }
    override func loadView() {
        NSLog("🔵🔵🔵 MI-SPEAKS-SHARE: loadView START 🔵🔵🔵")

        // Create view programmatically since we're not using a storyboard
        let view = UIView()
        view.backgroundColor = .clear
        self.view = view

        NSLog("🔵🔵🔵 MI-SPEAKS-SHARE: loadView END 🔵🔵🔵")
    }

    override func viewDidLoad() {
        NSLog("🔵🔵🔵 MI-SPEAKS-SHARE: viewDidLoad START 🔵🔵🔵")

        super.viewDidLoad()
        NSLog("🔵🔵🔵 MI-SPEAKS-SHARE: viewDidLoad - super called 🔵🔵🔵")
    }

    override func viewWillAppear(_ animated: Bool) {
        NSLog("🔵🔵🔵 MI-SPEAKS-SHARE: viewWillAppear START 🔵🔵🔵")

        super.viewWillAppear(animated)

        NSLog("🔵🔵🔵 MI-SPEAKS-SHARE: viewWillAppear - super called 🔵🔵🔵")

        guard let extensionItems = extensionContext?.inputItems as? [NSExtensionItem] else {
            NSLog("🔵 MI-SPEAKS-SHARE: ❌ No extension items found")
            showErrorAlert(message: "Unable to access shared content. Please try again.")
            return
        }

        NSLog("🔵 MI-SPEAKS-SHARE: Got \(extensionItems.count) extension items")

        let attachments = extensionItems.compactMap { $0.attachments }.flatMap { $0 }

        guard !attachments.isEmpty else {
            NSLog("🔵 MI-SPEAKS-SHARE: ❌ No attachments found")
            showErrorAlert(message: "No content found to share.")
            return
        }

        NSLog("🔵 MI-SPEAKS-SHARE: Processing \(attachments.count) attachments")

        // Use dispatch group to wait for all items to load
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "com.blaineam.Mi-Speaks.ShareProcessing")

        var collectedTexts: [String] = []
        var collectedFileURLs: [URL] = []
        var collectedWebURLs: [URL] = []

        for (index, itemProvider) in attachments.enumerated() {
            NSLog("🔵 MI-SPEAKS-SHARE: Attachment \(index): \(itemProvider.registeredTypeIdentifiers.joined(separator: ", "))")

            // Check what types this attachment conforms to
            let hasText = itemProvider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
            let hasURL = itemProvider.hasItemConformingToTypeIdentifier(UTType.url.identifier)
            let hasPDF = itemProvider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier)
            let hasImage = itemProvider.hasItemConformingToTypeIdentifier(UTType.image.identifier)

            NSLog("🔵 MI-SPEAKS-SHARE: Types - Text:\(hasText) URL:\(hasURL) PDF:\(hasPDF) Image:\(hasImage)")

            // Priority order: PDF > Image > Plain Text > URL
            // This ensures files are processed over their URLs
            if hasPDF {
                NSLog("🔵 MI-SPEAKS-SHARE: Loading PDF from attachment \(index)")
                group.enter()

                itemProvider.loadItem(forTypeIdentifier: UTType.pdf.identifier, options: nil) { item, error in
                    defer { group.leave() }

                    if let error = error {
                        NSLog("🔵 MI-SPEAKS-SHARE: ❌ Error loading PDF: \(error.localizedDescription)")
                        return
                    }

                    if let url = item as? URL {
                        NSLog("🔵 MI-SPEAKS-SHARE: ✅ Got PDF URL: \(url.lastPathComponent)")
                        queue.sync {
                            collectedFileURLs.append(url)
                        }
                    } else {
                        NSLog("🔵 MI-SPEAKS-SHARE: ⚠️  PDF item is not a URL: \(String(describing: item))")
                    }
                }
            } else if hasImage {
                NSLog("🔵 MI-SPEAKS-SHARE: Loading Image from attachment \(index)")
                group.enter()

                // Try to load as image using public.image which covers all formats
                itemProvider.loadItem(forTypeIdentifier: UTType.image.identifier, options: nil) { item, error in
                    defer { group.leave() }

                    if let error = error {
                        NSLog("🔵 MI-SPEAKS-SHARE: ❌ Error loading image: \(error.localizedDescription)")
                        return
                    }

                    if let url = item as? URL {
                        NSLog("🔵 MI-SPEAKS-SHARE: ✅ Got Image URL: \(url.lastPathComponent)")
                        queue.sync {
                            collectedFileURLs.append(url)
                        }
                    } else if let data = item as? Data {
                        NSLog("🔵 MI-SPEAKS-SHARE: ✅ Got Image Data (\(data.count) bytes), saving to temp file")
                        // Save data to temporary file
                        let tempURL = FileManager.default.temporaryDirectory
                            .appendingPathComponent(UUID().uuidString)
                            .appendingPathExtension("png")
                        do {
                            try data.write(to: tempURL)
                            queue.sync {
                                collectedFileURLs.append(tempURL)
                            }
                        } catch {
                            NSLog("🔵 MI-SPEAKS-SHARE: ❌ Failed to save image data: \(error)")
                        }
                    } else {
                        NSLog("🔵 MI-SPEAKS-SHARE: ⚠️  Image item is neither URL nor Data: \(String(describing: item))")
                    }
                }
            } else if hasText {
                NSLog("🔵 MI-SPEAKS-SHARE: Loading Text from attachment \(index)")
                group.enter()

                itemProvider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, error in
                    defer { group.leave() }

                    if let error = error {
                        NSLog("🔵 MI-SPEAKS-SHARE: ❌ Error loading text: \(error.localizedDescription)")
                        return
                    }

                    var extractedText: String? = nil

                    if let string = item as? String {
                        NSLog("🔵 MI-SPEAKS-SHARE: ✅ Got String directly (\(string.count) chars)")
                        extractedText = string
                    } else if let data = item as? Data {
                        NSLog("🔵 MI-SPEAKS-SHARE: ✅ Got Data (\(data.count) bytes), converting to string")
                        extractedText = String(data: data, encoding: .utf8)
                    } else if let url = item as? URL {
                        NSLog("🔵 MI-SPEAKS-SHARE: ✅ Got URL for text: \(url)")
                        if url.isFileURL {
                            extractedText = try? String(contentsOf: url, encoding: .utf8)
                        }
                    }

                    if let text = extractedText, !text.isEmpty {
                        NSLog("🔵 MI-SPEAKS-SHARE: ✅ Extracted text (\(text.count) chars): \(String(text.prefix(100)))...")
                        queue.sync {
                            collectedTexts.append(text)
                        }
                    } else {
                        NSLog("🔵 MI-SPEAKS-SHARE: ⚠️  Failed to extract text from: \(String(describing: item))")
                    }
                }
            } else if hasURL {
                NSLog("🔵 MI-SPEAKS-SHARE: Loading URL from attachment \(index)")
                group.enter()

                itemProvider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, error in
                    defer { group.leave() }

                    if let error = error {
                        NSLog("🔵 MI-SPEAKS-SHARE: ❌ Error loading URL: \(error.localizedDescription)")
                        return
                    }

                    if let url = item as? URL {
                        NSLog("🔵 MI-SPEAKS-SHARE: ✅ Got URL: \(url.absoluteString)")
                        queue.sync {
                            collectedWebURLs.append(url)
                        }
                    } else {
                        NSLog("🔵 MI-SPEAKS-SHARE: ⚠️  URL item is not a URL: \(String(describing: item))")
                    }
                }
            } else {
                NSLog("🔵 MI-SPEAKS-SHARE: ⚠️  Unknown attachment type at index \(index)")
            }
        }

        // Wait for all items to load, then process
        group.notify(queue: .main) {
            NSLog("🔵 MI-SPEAKS-SHARE: ✅ All items loaded - Texts:\(collectedTexts.count) Files:\(collectedFileURLs.count) URLs:\(collectedWebURLs.count)")

            self.processLoadedContent(
                texts: collectedTexts,
                fileURLs: collectedFileURLs,
                webURLs: collectedWebURLs
            )
        }
    }

    func processLoadedContent(texts: [String], fileURLs: [URL], webURLs: [URL]) {
        NSLog("🔵 MI-SPEAKS-SHARE: Processing loaded content...")

        // Priority: direct text > file URLs (PDFs/Images) > web URLs
        // Note: We can have mixed content, e.g., 3 PDFs + 2 images in one share
        if !texts.isEmpty {
            let combinedText = texts.joined(separator: "\n\n")
            NSLog("🔵 MI-SPEAKS-SHARE: Saving text directly (\(combinedText.count) characters)")
            saveToAppGroup(text: combinedText)
        } else if !fileURLs.isEmpty {
            NSLog("🔵 MI-SPEAKS-SHARE: Processing \(fileURLs.count) file(s)")
            for url in fileURLs {
                NSLog("🔵 MI-SPEAKS-SHARE: - \(url.lastPathComponent)")
            }

            // Preparations.batch() handles multiple PDFs and images
            Preparations().batch(fileURLs) { text in
                NSLog("🔵 MI-SPEAKS-SHARE: ✅ Batch complete (\(text.count) characters)")
                self.saveToAppGroup(text: text)
            }
        } else if !webURLs.isEmpty {
            // Fetch web page content
            NSLog("🔵 MI-SPEAKS-SHARE: Fetching \(webURLs.count) web URL(s)")
            fetchWebContent(from: webURLs) { combinedText in
                NSLog("🔵 MI-SPEAKS-SHARE: ✅ Web fetch complete (\(combinedText.count) characters)")
                self.saveToAppGroup(text: combinedText)
            }
        } else {
            NSLog("🔵 MI-SPEAKS-SHARE: ⚠️  No content to process")
            showErrorAlert(message: "This type of content isn't supported yet.")
        }
    }

    func saveToAppGroup(text: String) {
        guard !text.isEmpty else {
            NSLog("🔵 MI-SPEAKS-SHARE: ❌ Empty text")
            showErrorAlert(message: "Unable to extract text from this content.")
            return
        }

        guard let defaults = UserDefaults(suiteName: "group.com.blaineam.Mi-Speaks") else {
            NSLog("🔵 MI-SPEAKS-SHARE: ❌ Failed to get app group UserDefaults")
            showErrorAlert(message: "Unable to save. Please restart Mi Speaks and try again.")
            return
        }

        NSLog("🔵 MI-SPEAKS-SHARE: Saving \(text.count) chars: \(String(text.prefix(100)))...")

        // Get existing queue or create new one
        var queue = defaults.stringArray(forKey: "Mi-Speaks-Speech-Queue") ?? []

        // Append new speech to queue
        queue.append(text)

        // Save updated queue
        defaults.set(queue, forKey: "Mi-Speaks-Speech-Queue")

        // Force synchronization
        let synced = defaults.synchronize()
        NSLog("🔵 MI-SPEAKS-SHARE: Synchronize result: \(synced)")

        // Verify the data was saved
        if let savedQueue = defaults.stringArray(forKey: "Mi-Speaks-Speech-Queue"), !savedQueue.isEmpty {
            NSLog("🔵 MI-SPEAKS-SHARE: ✅ VERIFIED: Queue has \(savedQueue.count) item(s)")
            showCompletionAlert()
        } else {
            NSLog("🔵 MI-SPEAKS-SHARE: ❌ VERIFICATION FAILED")
            showErrorAlert(message: "Unable to save content. Please try again.")
        }
    }

    func fetchWebContent(from urls: [URL], completion: @escaping (String) -> Void) {
        var fetchedTexts: [String] = []
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "com.blaineam.Mi-Speaks.WebFetch")

        for (index, url) in urls.enumerated() {
            NSLog("🔵 MI-SPEAKS-SHARE: Fetching URL \(index + 1)/\(urls.count): \(url.absoluteString)")
            group.enter()

            let task = URLSession.shared.dataTask(with: url) { data, response, error in
                defer { group.leave() }

                if let error = error {
                    NSLog("🔵 MI-SPEAKS-SHARE: ❌ Error fetching URL: \(error.localizedDescription)")
                    queue.sync {
                        fetchedTexts.append("Error loading \(url.absoluteString): \(error.localizedDescription)")
                    }
                    return
                }

                guard let data = data, let htmlString = String(data: data, encoding: .utf8) else {
                    NSLog("🔵 MI-SPEAKS-SHARE: ❌ Could not decode HTML")
                    queue.sync {
                        fetchedTexts.append("Error: Could not decode \(url.absoluteString)")
                    }
                    return
                }

                let extractedText = self.extractTextFromHTML(htmlString)
                NSLog("🔵 MI-SPEAKS-SHARE: ✅ Extracted \(extractedText.count) chars from HTML")
                queue.sync {
                    fetchedTexts.append(extractedText)
                }
            }
            task.resume()
        }

        group.notify(queue: .main) {
            let combinedText = fetchedTexts.joined(separator: "\n\n---\n\n")
            completion(combinedText)
        }
    }

    func decodeNumericHTMLEntities(_ text: String) -> String {
        var result = text

        // Decode decimal entities like &#8217;
        let decimalPattern = "&#(\\d+);"
        if let regex = try? NSRegularExpression(pattern: decimalPattern, options: []) {
            let nsString = result as NSString
            let matches = regex.matches(in: result, options: [], range: NSRange(location: 0, length: nsString.length))

            // Process matches in reverse to avoid index issues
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

            // Process matches in reverse to avoid index issues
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

    func extractTextFromHTML(_ html: String) -> String {
        var text = html

        // Extract title from <title> tag BEFORE decoding entities
        // This prevents entity characters from interfering with tag removal
        var title = ""
        if let titleRange = text.range(of: "<title[^>]*>([\\s\\S]*?)</title>", options: .regularExpression) {
            let titleTag = String(text[titleRange])
            var titleText = titleTag.replacingOccurrences(of: "<title[^>]*>", with: "", options: .regularExpression)
                .replacingOccurrences(of: "</title>", with: "", options: .regularExpression)
            // Decode entities in title after tag removal
            titleText = decodeNumericHTMLEntities(titleText)
            titleText = decodeNamedHTMLEntities(titleText)
            title = titleText.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Try to find main content area (article, main, or highest content density)
        let contentPatterns = [
            "<article[^>]*>([\\s\\S]*?)</article>",
            "<main[^>]*>([\\s\\S]*?)</main>",
            "<div[^>]*(?:class|id)=[\"'][^\"']*(?:content|article|post|entry|main)[^\"']*[\"'][^>]*>([\\s\\S]*?)</div>"
        ]

        var mainContent = text
        for pattern in contentPatterns {
            if let range = text.range(of: pattern, options: .regularExpression) {
                mainContent = String(text[range])
                NSLog("🔵 MI-SPEAKS-SHARE: Found main content using pattern")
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

        // Remove all remaining HTML tags - using a more robust pattern that handles attributes with special characters
        // First pass: remove tags with quoted attributes (handles class="..." or class='...')
        text = text.replacingOccurrences(of: "<[^>]*?(?:\"[^\"]*\"|'[^']*')*[^>]*?>", with: "", options: .regularExpression)
        // Second pass: remove any remaining simple tags
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)

        // Decode entities one more time to catch any that were in attributes or generated during processing
        text = decodeNumericHTMLEntities(text)
        text = decodeNamedHTMLEntities(text)

        // Remove CSS class fragments that leaked through (Tailwind, data attributes, etc.)
        // Remove patterns like [data-slot=icon], [&>...], and CSS utility class fragments
        text = text.replacingOccurrences(of: "\\[data-[^\\]]+\\][^\\s]*", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\[&>[^\\]]+\\][^\\s]*", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\[[^\\]]*slot[^\\]]*\\][^\\s]*", with: "", options: .regularExpression)
        // Remove standalone CSS class patterns like :-mx-0.5, :my-0.5, :size-5, :text-[...]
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

    func decodeNamedHTMLEntities(_ text: String) -> String {
        var result = text

        // Expanded list of named HTML entities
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
                // Auto-dismiss after 1.5 seconds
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
        NSLog("🔵 MI-SPEAKS-SHARE: 🏁 Completing request")
        extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
    }
}
