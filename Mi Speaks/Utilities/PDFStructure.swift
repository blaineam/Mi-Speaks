//
//  PDFStructure.swift
//  Mi Speaks
//
//  What a PDF import keeps besides the text.
//
//  Import used to flatten every page into one `String` and discard everything
//  else, which made two things impossible: showing the page a sentence came
//  from, and jumping to a chapter. Both need the same thing — a map from a
//  character offset in the speech text back to a place in the document.
//
//  Offsets here are UTF-16 (`NSRange` convention), because that is what
//  PDFKit's `attributedString` and `selection(for:)` work in, and the
//  whole point of this type is to hand positions back to PDFKit.
//

import Foundation
import PDFKit

struct PDFStructure: Codable, Equatable {

    /// One page's slice of the speech text.
    struct Page: Codable, Equatable {
        let index: Int
        let location: Int
        let length: Int

        var range: NSRange { NSRange(location: location, length: length) }
    }

    /// An entry from the document outline, or a detected heading.
    struct Chapter: Codable, Equatable, Identifiable {
        var id: String { "\(level)-\(location)-\(title)" }
        let title: String
        /// Nesting depth from the outline; 0 is top level.
        let level: Int
        /// Where the chapter starts in the speech text.
        let location: Int
        let pageIndex: Int
        /// True when this came from the PDF's own outline rather than from
        /// heuristics, which is worth showing differently — a detected
        /// heading is a guess.
        let isFromOutline: Bool
    }

    var pages: [Page]
    var chapters: [Chapter]
    /// Total length of the extracted text, for bounds checks after an edit.
    var textLength: Int

    static let empty = PDFStructure(pages: [], chapters: [], textLength: 0)

    /// Join detected headings that are really one heading wrapped over lines.
    ///
    /// Detection works line by line, so a large-font title set across four
    /// lines arrived as four "chapters" — a lease's "(i) Apple Watch Ultra 4 /
    /// GPS + Cellular 49mm / Black Titanium Case with / Burgundy Alpine Loop -",
    /// each starting one character after the previous one ended. The chapter
    /// menu listed all four, and the lock screen named the last of them for
    /// the whole document. A heading that begins where the previous one ends
    /// (allowing for the line break) continues it. Outline entries are
    /// authored, so they are never joined.
    static func mergingWrappedHeadings(_ chapters: [Chapter]) -> [Chapter] {
        var merged: [Chapter] = []
        for chapter in chapters {
            if let previous = merged.last,
               !previous.isFromOutline, !chapter.isFromOutline,
               previous.pageIndex == chapter.pageIndex,
               previous.level == chapter.level {
                let previousEnd = previous.location + (previous.title as NSString).length
                if (1...2).contains(chapter.location - previousEnd) {
                    merged[merged.count - 1] = Chapter(
                        title: previous.title + " " + chapter.title,
                        level: previous.level,
                        location: previous.location,
                        pageIndex: previous.pageIndex,
                        isFromOutline: false
                    )
                    continue
                }
            }
            merged.append(chapter)
        }
        return merged
    }

    /// The same structure with wrapped headings joined. Applied when a
    /// structure is loaded, so documents imported before the fix are corrected
    /// without being imported again.
    var normalized: PDFStructure {
        var copy = self
        copy.chapters = Self.mergingWrappedHeadings(chapters)
        return copy
    }

    var isEmpty: Bool { pages.isEmpty }
    var pageCount: Int { pages.count }

    // MARK: - Lookup

    /// The page containing `location`, and how far into that page it falls.
    ///
    /// Clamped rather than optional: a reader asking "which page am I on"
    /// always deserves an answer, and the text can have been edited since
    /// import.
    func position(for location: Int) -> (pageIndex: Int, offsetInPage: Int)? {
        guard !pages.isEmpty else { return nil }
        let clamped = max(0, location)
        for page in pages where clamped >= page.location && clamped < page.location + page.length {
            return (page.index, clamped - page.location)
        }
        // Past the end: the last page.
        if let last = pages.last, clamped >= last.location + last.length {
            return (last.index, max(0, last.length - 1))
        }
        return (pages[0].index, 0)
    }

    /// Where a page begins in the speech text, for "jump to page".
    func location(ofPage pageIndex: Int) -> Int? {
        pages.first { $0.index == pageIndex }?.location
    }

    /// The chapter containing `location` — the last one at or before it.
    func chapter(at location: Int) -> Chapter? {
        chapters.last { $0.location <= location }
    }
}

// MARK: - Extraction

enum PDFImporter {

    /// Pages are joined with a blank line rather than concatenated directly.
    ///
    /// The old import appended page strings back to back, which ran the last
    /// word of one page into the first word of the next — both for the reader
    /// and for sentence splitting. A paragraph break is also a sentence
    /// boundary, which is what a page break actually is.
    static let pageSeparator = "\n\n"

    struct Result {
        let text: String
        let structure: PDFStructure
    }

    /// Extract text plus structure. Returns nil when the file cannot be read
    /// or holds no extractable text (a scan with no text layer, say).
    static func load(_ document: PDFDocument) -> Result? {
        var text = ""
        var pages: [PDFStructure.Page] = []
        text.reserveCapacity(document.pageCount * 2_000)

        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            // `page.string`, NOT `attributedString.string`: character offsets
            // here are handed back to `PDFPage.selection(for:)` to draw the
            // highlight, and that method indexes into `string`. Using a
            // different source risks an off-by-N that would put the highlight
            // on the wrong word.
            let contents = page.string ?? page.attributedString?.string ?? ""
            let start = (text as NSString).length
            text += contents
            let length = (text as NSString).length - start
            // Keep zero-length pages out of the map so a lookup cannot land on
            // a page with nothing to highlight.
            if length > 0 {
                pages.append(.init(index: index, location: start, length: length))
            }
            if index < document.pageCount - 1 {
                text += pageSeparator
            }
        }

        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        let structure = PDFStructure(
            pages: pages,
            chapters: chapters(in: document, pages: pages),
            textLength: (text as NSString).length
        )
        return Result(text: text, structure: structure)
    }

    /// The document's own outline, or detected headings when it has none.
    static func chapters(
        in document: PDFDocument,
        pages: [PDFStructure.Page]
    ) -> [PDFStructure.Chapter] {
        let fromOutline = outlineChapters(in: document, pages: pages)
        // Two entries is not a table of contents — some PDFs carry a stub
        // outline with only "Cover", which is worse than detecting headings.
        if fromOutline.count > 2 { return fromOutline }
        let detected = detectedChapters(in: document, pages: pages)
        return detected.count > fromOutline.count ? detected : fromOutline
    }

    private static func outlineChapters(
        in document: PDFDocument,
        pages: [PDFStructure.Page]
    ) -> [PDFStructure.Chapter] {
        guard let root = document.outlineRoot else { return [] }
        var result: [PDFStructure.Chapter] = []

        func walk(_ node: PDFOutline, level: Int) {
            for childIndex in 0..<node.numberOfChildren {
                guard let child = node.child(at: childIndex) else { continue }
                let title = (child.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty,
                   let page = child.destination?.page ?? child.action.flatMap(destinationPage),
                   let pageIndex = pageIndexOf(page, in: document),
                   let location = pages.first(where: { $0.index == pageIndex })?.location {
                    result.append(.init(
                        title: title, level: level, location: location,
                        pageIndex: pageIndex, isFromOutline: true
                    ))
                }
                walk(child, level: level + 1)
            }
        }
        walk(root, level: 0)
        return result.sorted { $0.location < $1.location }
    }

    private static func destinationPage(_ action: PDFAction) -> PDFPage? {
        (action as? PDFActionGoTo)?.destination.page
    }

    private static func pageIndexOf(_ page: PDFPage, in document: PDFDocument) -> Int? {
        let index = document.index(for: page)
        return index == NSNotFound ? nil : index
    }

    /// Heuristic headings for PDFs with no outline, which is most scanned or
    /// exported books.
    ///
    /// A heading is a short line, set in a font noticeably larger than the
    /// document's body text, at the start of its own line. Deliberately
    /// conservative: a missed chapter is a minor annoyance, but a list of forty
    /// false chapters makes the feature useless.
    static func detectedChapters(
        in document: PDFDocument,
        pages: [PDFStructure.Page]
    ) -> [PDFStructure.Chapter] {
        var sizes: [CGFloat: Int] = [:]
        var candidates: [(size: CGFloat, title: String, pageIndex: Int, offset: Int)] = []

        for page in pages {
            guard let attributed = document.page(at: page.index)?.attributedString else { continue }
            let full = attributed.string as NSString
            attributed.enumerateAttribute(
                .font, in: NSRange(location: 0, length: attributed.length)
            ) { value, range, _ in
                guard let font = value as? UIFont else { return }
                let rounded = (font.pointSize * 2).rounded() / 2
                sizes[rounded, default: 0] += range.length

                // Per LINE, not per attribute run. A run covers everything in
                // the same font, so a running header and a chapter title set
                // in the same size arrive as one string — and then differ
                // between pages, which defeats de-duplication.
                let runText = full.substring(with: range)
                var offset = range.location
                for rawLine in runText.components(separatedBy: .newlines) {
                    let lineLength = (rawLine as NSString).length
                    defer { offset += lineLength + 1 }
                    let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard (2...60).contains(line.count),
                          line.rangeOfCharacter(from: .letters) != nil
                    else { continue }
                    let leading = lineLength - (rawLine.drop(while: \.isWhitespace) as NSString?)!.length
                    candidates.append((
                        rounded, line, page.index, page.location + offset + max(0, leading)
                    ))
                }
            }
        }

        // Body text is whatever size the most characters are set in.
        guard let bodySize = sizes.max(by: { $0.value < $1.value })?.key else { return [] }
        let threshold = bodySize * 1.2

        let large = candidates.filter { $0.size >= threshold }

        // A running header appears on many pages by definition, so anything
        // occurring on more than one page is furniture rather than a chapter.
        var pagesPerTitle: [String: Set<Int>] = [:]
        for candidate in large {
            pagesPerTitle[candidate.title.lowercased(), default: []].insert(candidate.pageIndex)
        }

        var seen = Set<String>()
        let found: [PDFStructure.Chapter] = large
            .sorted { $0.offset < $1.offset }
            .compactMap { candidate in
                let key = candidate.title.lowercased()
                guard (pagesPerTitle[key]?.count ?? 0) <= 1 else { return nil }
                guard seen.insert(key).inserted else { return nil }
                return PDFStructure.Chapter(
                    title: candidate.title, level: 0, location: candidate.offset,
                    pageIndex: candidate.pageIndex, isFromOutline: false
                )
            }
        return PDFStructure.mergingWrappedHeadings(found)
    }
}
