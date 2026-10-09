//
//  ChapterListView.swift
//  Mi Speaks
//
//  Jump to a chapter of an imported PDF.
//
//  Entries come from the document's own outline where it has one. Where it
//  does not — which is most exported or scanned books — they are detected from
//  font size, and those are marked as such: a detected heading is a guess, and
//  a reader deserves to know which list they are looking at.
//

import SwiftUI

struct ChapterListView: View {
    let structure: PDFStructure
    let onSelect: (PDFStructure.Chapter) -> Void

    @Environment(\.dismiss) private var dismiss

    private var isDetected: Bool {
        structure.chapters.contains { !$0.isFromOutline }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(structure.chapters.enumerated()), id: \.element.id) { index, chapter in
                        Button {
                            onSelect(chapter)
                        } label: {
                            HStack {
                                Text(chapter.title)
                                    .lineLimit(2)
                                    // Nested outline entries indent, so a real
                                    // table of contents reads like one.
                                    .padding(.leading, CGFloat(min(chapter.level, 3)) * 14)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text("p.\(chapter.pageIndex + 1)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier("chapters.row.\(index)")
                    }
                } footer: {
                    if isDetected {
                        Text("This book has no table of contents, so these headings were detected from the page layout and may be incomplete.")
                    }
                }
            }
            .accessibilityIdentifier("chapters.list")
            .navigationTitle(isDetected ? "Headings" : "Chapters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("chapters.done")
                }
            }
        }
    }
}
