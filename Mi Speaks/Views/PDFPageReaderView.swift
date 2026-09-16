//
//  PDFPageReaderView.swift
//  Mi Speaks
//
//  The spoken word highlighted on the page it came from.
//
//  The sentence reader shows extracted text, which loses the thing that makes
//  a book a book: the layout. This shows the real page and paints the word
//  being spoken where it actually sits, which is the read-along experience for
//  a PDF rather than a transcription of one.
//
//  The mechanism is `PDFPage.selection(for:)`: it takes a character range in
//  the page's own text — the same `page.string` the importer recorded its
//  per-page ranges from — and returns a `PDFSelection` whose `bounds(for:)`
//  give rects in PAGE space, which `PDFView.convert(_:from:)` turns into view
//  space. `characterBounds(at:)` looks like the right API for this and is not:
//  see `rects(on:for:)` below.
//

import PDFKit
import SwiftUI

struct PDFPageReaderView: UIViewRepresentable {

    let documentURL: URL
    let structure: PDFStructure
    /// Absolute character offset of the word being spoken, in the same space
    /// as the structure's page ranges.
    let wordLocation: Int
    let wordLength: Int
    /// Bumped by the caller to force a jump to a chapter or page.
    let jumpToken: Int
    let jumpTarget: Int?
    /// Absolute character offset of a word the reader tapped. Reading a page is
    /// not only listening — you see the paragraph you actually want and expect
    /// to be able to start there.
    let onTapWord: (Int) -> Void

    func makeUIView(context: Context) -> PDFHighlightingView {
        let view = PDFHighlightingView()
        view.load(documentURL)
        view.apply(structure: structure)
        view.onTapWord = onTapWord
        return view
    }

    func updateUIView(_ view: PDFHighlightingView, context: Context) {
        // Called on every update, not only at creation: the document can arrive
        // after the view does — attaching a PDF to the speech on screen — and
        // it changes when the speech does.
        view.load(documentURL)
        view.apply(structure: structure)
        view.onTapWord = onTapWord
        if view.lastJumpToken != jumpToken, let jumpTarget {
            view.lastJumpToken = jumpToken
            view.jump(toCharacter: jumpTarget)
        }
        view.highlight(character: wordLocation, length: wordLength)
    }
}

/// `PDFView` plus an overlay that paints the current word.
///
/// The highlight is a sibling view rather than a `PDFAnnotation`: an
/// annotation mutates the document, would be written back on save, and
/// redraws the whole page every time the word changes — roughly thirty times a
/// second while speaking.
final class PDFHighlightingView: UIView {

    private let pdfView = PDFView()
    private let highlightLayer = CAShapeLayer()
    private var structure: PDFStructure = .empty
    private var highlightedPageIndex: Int?
    private var highlightedRange: NSRange?
    private var scrollObservation: NSKeyValueObservation?
    private var loadedURL: URL?
    private let missingDocumentLabel = UILabel()
    var lastJumpToken = 0
    var onTapWord: ((Int) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.backgroundColor = .systemBackground
        pdfView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pdfView)
        NSLayoutConstraint.activate([
            pdfView.topAnchor.constraint(equalTo: topAnchor),
            pdfView.bottomAnchor.constraint(equalTo: bottomAnchor),
            pdfView.leadingAnchor.constraint(equalTo: leadingAnchor),
            pdfView.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])

        highlightLayer.fillColor = UIColor(named: "AccentColor")?.withAlphaComponent(0.45).cgColor
            ?? UIColor.systemPink.withAlphaComponent(0.45).cgColor
        highlightLayer.zPosition = 10
        layer.addSublayer(highlightLayer)

        missingDocumentLabel.text = String(
            localized: "This document's PDF isn't available. Attach it again to read the page."
        )
        missingDocumentLabel.font = .preferredFont(forTextStyle: .footnote)
        missingDocumentLabel.textColor = .secondaryLabel
        missingDocumentLabel.numberOfLines = 0
        missingDocumentLabel.textAlignment = .center
        missingDocumentLabel.isHidden = true
        missingDocumentLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(missingDocumentLabel)
        NSLayoutConstraint.activate([
            missingDocumentLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            missingDocumentLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            missingDocumentLabel.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.8),
        ])

        // Tap a word to read from there. Added to the PDFView itself rather
        // than the container so it shares the hit-testing PDFKit already does,
        // and set not to cancel touches so selection and scrolling still work.
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        tap.cancelsTouchesInView = false
        pdfView.addGestureRecognizer(tap)
    }

    /// Map a tap to the character under it, then out to an absolute offset in
    /// the speech text — the same space the highlight and the playback position
    /// use, so "start here" needs no further translation.
    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard let onTapWord else { return }
        let point = gesture.location(in: pdfView)
        guard let page = pdfView.page(for: point, nearest: true),
              let document = pdfView.document
        else { return }
        let pageIndex = document.index(for: page)
        guard pageIndex != NSNotFound,
              let start = structure.location(ofPage: pageIndex)
        else { return }
        let pagePoint = pdfView.convert(point, to: page)
        guard let offset = PDFTapMapping.offset(
            pageStart: start,
            character: page.characterIndex(at: pagePoint),
            pageTextLength: page.string?.count ?? 0
        ) else { return }
        onTapWord(offset)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        observeScrolling()
    }

    /// The highlight is painted in VIEW space, so every scroll slides the page
    /// out from under it and leaves the paint over the wrong words. PDFKit
    /// posts no scroll notification, so watch the scroll view it keeps inside
    /// itself and repaint. This is what made the highlight land a line or two
    /// off after the reader scrolled a word into view: the paint happened, and
    /// then the scroll moved everything beneath it.
    private func observeScrolling() {
        guard scrollObservation == nil,
              let scrollView = pdfView.subviews.compactMap({ $0 as? UIScrollView }).first
        else { return }
        scrollObservation = scrollView.observe(\.contentOffset) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.repaintHighlight() }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        observeScrolling()
        repaintHighlight()
    }

    /// Load, and RELOAD when the document changes.
    ///
    /// This used to bail whenever a document was already set, and
    /// `updateUIView` never called it at all — so the view kept whatever it got
    /// at creation. Switch speeches, or attach a PDF to the one on screen, and
    /// it went on showing the old document or, if the URL had pointed at
    /// nothing, a black page for ever.
    func load(_ url: URL) {
        guard url != loadedURL || pdfView.document == nil else { return }
        loadedURL = url
        pdfView.document = PDFDocument(url: url)
        // A missing or unreadable file leaves PDFView empty, which reads as a
        // solid black rectangle in dark mode. Say what happened instead.
        missingDocumentLabel.isHidden = pdfView.document != nil
    }

    func apply(structure: PDFStructure) {
        self.structure = structure
    }

    /// Show the page containing `location` and scroll it into view.
    func jump(toCharacter location: Int) {
        guard let position = structure.position(for: location),
              let page = pdfView.document?.page(at: position.pageIndex)
        else { return }
        pdfView.go(to: page)
        // Scroll to the character itself, not just the page: a chapter that
        // starts halfway down a page should not land at the top of it.
        if let rect = rects(
            on: page, for: NSRange(location: position.offsetInPage, length: 1)
        ).first {
            pdfView.go(to: rect, on: page)
        }
    }

    /// Paint the word at `character` for `length`, following it across pages.
    func highlight(character: Int, length: Int) {
        guard length > 0,
              let position = structure.position(for: character),
              let page = pdfView.document?.page(at: position.pageIndex)
        else {
            clear()
            return
        }

        let range = NSRange(location: position.offsetInPage, length: length)
        // This is called on every highlight tick, about thirty times a second,
        // so a word that has not moved does no work beyond the repaint the
        // scroll observer already handles.
        let moved = position.pageIndex != highlightedPageIndex || range != highlightedRange
        guard moved else { return }
        highlightedPageIndex = position.pageIndex
        highlightedRange = range

        // Follow the reader onto the next page automatically.
        if pdfView.currentPage != page {
            pdfView.go(to: page)
        }
        paint(range: range, on: page, scrollingIntoView: true)
    }

    /// Repaint the current word where it now sits. Never scrolls — it runs
    /// FROM a scroll, and asking to scroll here would fight the user.
    private func repaintHighlight() {
        guard let range = highlightedRange,
              let pageIndex = highlightedPageIndex,
              let page = pdfView.document?.page(at: pageIndex)
        else { return }
        paint(range: range, on: page, scrollingIntoView: false)
    }

    private func paint(range: NSRange, on page: PDFPage, scrollingIntoView: Bool) {
        let pageRects = rects(on: page, for: range)
        guard let firstPageRect = pageRects.first else {
            highlightLayer.path = nil
            return
        }
        let path = UIBezierPath()
        var viewUnion: CGRect?
        for pageRect in pageRects {
            let viewRect = pdfView.convert(pageRect, from: page)
            path.append(
                UIBezierPath(roundedRect: viewRect.insetBy(dx: -2, dy: -1), cornerRadius: 3)
            )
            viewUnion = viewUnion.map { $0.union(viewRect) } ?? viewRect
        }
        // No implicit animation: an interpolating highlight lags the audio and
        // reads as the wrong word being lit.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        highlightLayer.path = path.cgPath
        CATransaction.commit()

        // Keep the word on screen without fighting a user who is scrolling.
        // The scroll this starts comes back through the observer and repaints.
        if scrollingIntoView, let viewUnion,
           !bounds.insetBy(dx: 0, dy: 40).contains(viewUnion.origin) {
            pdfView.go(to: firstPageRect, on: page)
        }
    }

    private func clear() {
        highlightedRange = nil
        highlightedPageIndex = nil
        highlightLayer.path = nil
    }

    /// Rects for a character range, in page space — one per line it spans.
    ///
    /// This used `PDFPage.characterBounds(at:)`, the obvious API for it, and
    /// that was wrong: measured against a real document, `characterBounds`
    /// does NOT agree with the `page.string` offsets the importer records.
    /// Asked for the ten characters of "lighthouse" at the offset where
    /// `page.string` has exactly that word, it returned a rect 323 pt wide and
    /// two lines tall — so the highlight painted a block over the wrong
    /// sentence. `selection(for:)` indexes the same string the importer read
    /// and hands back precisely the word (62 pt, one line), and
    /// `selectionsByLine()` keeps a word that wraps from being painted as one
    /// slab across both lines.
    private func rects(on page: PDFPage, for range: NSRange) -> [CGRect] {
        let pageLength = (page.string as NSString?)?.length ?? 0
        guard range.length > 0, range.location >= 0, range.location < pageLength else {
            return []
        }
        let clamped = NSRange(
            location: range.location,
            length: min(range.length, pageLength - range.location)
        )
        guard let selection = page.selection(for: clamped) else { return [] }
        let byLine = selection.selectionsByLine()
        return (byLine.isEmpty ? [selection] : byLine)
            .map { $0.bounds(for: page) }
            .filter { !$0.isNull && !$0.isEmpty }
    }
}

/// Turning "the character PDFKit says is under this point" into an offset in
/// the speech text, kept apart from the view so the arithmetic is testable.
enum PDFTapMapping {
    /// `nil` for a tap that didn't land on text.
    ///
    /// PDFKit reports "no character here" two different ways depending on which
    /// path it took: `-1`, and `NSNotFound` — which is `Int.max`, passes a
    /// `>= 0` test, and OVERFLOWED the addition here. Tapping a margin, or the
    /// gap between two words, trapped on the main thread and took the app down
    /// (EXC_BREAKPOINT in handleTap, device crash 2026-09-15). The page's own
    /// text length bounds it as well, so no answer from PDFKit can produce an
    /// offset that isn't on this page.
    static func offset(pageStart: Int, character: Int, pageTextLength: Int) -> Int? {
        guard character >= 0, character != NSNotFound, character < pageTextLength
        else { return nil }
        return pageStart + character
    }

    /// Move `character` back to the first character of the word it falls in.
    ///
    /// PDFKit answers with the exact character under the finger, which is
    /// mid-word for most taps. Reading is word-granular, so an offset pointing
    /// at the "d" of "delivery" should begin at "delivery" and highlight it —
    /// not begin at whatever the following word turns out to be.
    static func startOfWord(containing character: Int, in text: NSString) -> Int {
        guard character > 0, character < text.length else { return max(0, character) }
        let separators = CharacterSet.whitespacesAndNewlines
        var index = character
        // A tap that lands in the gap between words belongs to the word after
        // it, which is what the eye is pointing at.
        if separators.contains(unicodeScalar(text.character(at: index))) {
            while index < text.length,
                  separators.contains(unicodeScalar(text.character(at: index))) {
                index += 1
            }
            return index
        }
        while index > 0,
              !separators.contains(unicodeScalar(text.character(at: index - 1))) {
            index -= 1
        }
        return index
    }

    private static func unicodeScalar(_ unit: unichar) -> Unicode.Scalar {
        Unicode.Scalar(unit) ?? " "
    }
}
