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
//  The mechanism is `PDFPage.characterBounds(at:)`: for each character of the
//  current word it gives a rect in PAGE space, which the union of and
//  `PDFView.convert(_:from:)` turns into view space. That is why the importer
//  records per-page character ranges from `page.string` — the offsets have to
//  be the ones `characterBounds` indexes.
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

    func makeUIView(context: Context) -> PDFHighlightingView {
        let view = PDFHighlightingView()
        view.load(documentURL)
        view.apply(structure: structure)
        return view
    }

    func updateUIView(_ view: PDFHighlightingView, context: Context) {
        view.apply(structure: structure)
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
    private var lastPageIndex: Int?
    private var lastRange: NSRange?
    var lastJumpToken = 0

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
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func load(_ url: URL) {
        guard pdfView.document == nil else { return }
        pdfView.document = PDFDocument(url: url)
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
        if let rect = bounds(on: page, from: position.offsetInPage, length: 1) {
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
        // Skip the work when nothing moved; this is called on every highlight
        // tick, about thirty times a second.
        if position.pageIndex == lastPageIndex, range == lastRange { return }
        lastRange = range

        // Follow the reader onto the next page automatically.
        if position.pageIndex != lastPageIndex {
            lastPageIndex = position.pageIndex
            if pdfView.currentPage != page {
                pdfView.go(to: page)
            }
        }

        guard let pageRect = bounds(on: page, from: range.location, length: range.length) else {
            clear()
            return
        }
        let viewRect = pdfView.convert(pageRect, from: page)
        let path = UIBezierPath(
            roundedRect: viewRect.insetBy(dx: -2, dy: -1), cornerRadius: 3
        )
        // No implicit animation: an interpolating highlight lags the audio and
        // reads as the wrong word being lit.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        highlightLayer.path = path.cgPath
        CATransaction.commit()

        // Keep the word on screen without fighting a user who is scrolling.
        if !bounds.insetBy(dx: 0, dy: 40).contains(viewRect.origin) {
            pdfView.go(to: pageRect, on: page)
        }
    }

    private func clear() {
        lastRange = nil
        highlightLayer.path = nil
    }

    /// Union of the character rects for a range, in page space.
    ///
    /// Characters are asked for individually because `characterBounds` is
    /// per-character; a word that wraps a line produces a union spanning both,
    /// which is the honest shape for it.
    private func bounds(on page: PDFPage, from location: Int, length: Int) -> CGRect? {
        let pageLength = (page.string as NSString?)?.length ?? 0
        guard location >= 0, location < pageLength else { return nil }
        let end = min(location + length, pageLength)
        var union: CGRect?
        for index in location..<end {
            let rect = page.characterBounds(at: index)
            guard !rect.isNull, !rect.isEmpty else { continue }
            union = union.map { $0.union(rect) } ?? rect
        }
        return union
    }
}
