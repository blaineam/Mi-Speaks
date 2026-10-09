//
//  ShareContent.swift
//  Mi Speaks Share
//
//  The share extension's decisions and text handling, kept apart from the
//  view controller so they can be unit-tested: which of the shared items is
//  acted on, how a fetched page becomes readable text, and how a shared PDF
//  is kept in the App Group for the app to import (SharedPDFInbox).
//
//  Compiled into the Share extension and the unit-test bundle only.
//

import Foundation
import os.log

private let logger = Logger(subsystem: "com.blaineam.Mi-Speaks.Share", category: "ShareExtension")

enum ShareContent {

    /// The app group both targets can read and write.
    static let appGroup = "group.com.blaineam.Mi-Speaks"

    /// Shared PDFs are handed to the app as FILES, queued here by filename and
    /// kept in `sharedPDFDirectory` until the app imports them. Keep in step with
    /// `SharedPDFInbox` in the app.
    static let sharedPDFQueueKey = "Mi-Speaks-PDF-Queue"
    static let sharedPDFDirectory = "SharedPDFs"

    static var appGroupContainer: URL? {
        #if DEBUG
        if let containerOverride { return containerOverride }
        #endif
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
    }

    #if DEBUG
    /// Tests only: an unsigned test host has no App Group container at all.
    nonisolated(unsafe) static var containerOverride: URL?
    #endif

    /// What to do with everything the share sheet handed over, once loaded.
    enum Action: Equatable {
        /// Save the shared text (joined) as one speech.
        case saveText(String)
        /// Import these files (images, text files) through Preparations.
        case importFiles([URL])
        /// Fetch these web pages and save what they say.
        case fetch([URL])
        /// Only PDFs were shared; they are already queued.
        case pdfsOnly
        /// Nothing usable.
        case unsupported
    }

    /// Text wins over files, files over web addresses. Apps sharing a PDF
    /// often attach its web address as well. Fetching that "page" found a
    /// PDF, failed to decode it as text, and saved the error message as a
    /// second document — which then opened instead of the PDF. The address is
    /// the same document; it isn't fetched.
    static func action(texts: [String], fileURLs: [URL], webURLs: [URL], pdfs: [String]) -> Action {
        let webURLs = pdfs.isEmpty ? webURLs : []
        if !texts.isEmpty {
            return .saveText(texts.joined(separator: "\n\n"))
        } else if !fileURLs.isEmpty {
            return .importFiles(fileURLs)
        } else if !webURLs.isEmpty {
            return .fetch(webURLs)
        } else if !pdfs.isEmpty {
            return .pdfsOnly
        } else {
            return .unsupported
        }
    }

    /// Copy a shared file into the app group, returning its new filename.
    static func copyIntoAppGroup(_ source: URL, container: URL? = appGroupContainer) -> String? {
        guard let container else { return nil }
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
    static func writeIntoAppGroup(_ data: Data, container: URL? = appGroupContainer) -> String? {
        guard let container else { return nil }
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
    static func isPDF(data: Data, response: URLResponse?) -> Bool {
        if response?.mimeType?.lowercased() == "application/pdf" { return true }
        return data.prefix(5) == Data("%PDF-".utf8)
    }

    static func decodeNumericHTMLEntities(_ text: String) -> String {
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

    /// Readable text from a fetched web page: the main content area, minus
    /// scripts, styles, navigation, ads and leaked CSS, with entities decoded
    /// and the page title first.
    static func extractTextFromHTML(_ html: String) -> String {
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

    static func decodeNamedHTMLEntities(_ text: String) -> String {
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
}
