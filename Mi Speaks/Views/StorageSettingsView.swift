//
//  StorageSettingsView.swift
//  Mi Speaks
//
//  What Mi Speaks is keeping, and how to get it back.
//
//  Three things now occupy real space, and until this screen existed there was
//  no way to see any of them, let alone reclaim them: the Studio Voices model
//  (~325 MB), imported PDFs kept so a speech can be shown on its own page, and
//  audio prepared ahead of playback. Offering a number without a way to
//  act on it would just be worrying, so each row can be cleared.
//

import SwiftUI

@MainActor
struct StorageSettingsView: View {

    @StateObject private var installer = StudioVoiceInstaller()

    @State private var pdfBytes: Int64 = 0
    @State private var preparedBytes: Int64 = 0
    @State private var modelBytes: Int64 = 0
    @State private var confirmingModelRemoval = false

    private func confirmModelRemoval() { confirmingModelRemoval = true }

    private var clearModel: (@MainActor @Sendable () -> Void)? {
        modelBytes > 0 ? confirmModelRemoval : nil
    }
    private var clearPDFsAction: (@MainActor @Sendable () -> Void)? {
        pdfBytes > 0 ? clearPDFs : nil
    }
    private var clearPreparedAction: (@MainActor @Sendable () -> Void)? {
        preparedBytes > 0 ? clearPrepared : nil
    }

    private var modelSection: some View {
        Section {
            row(
                title: "Studio voice model",
                detail: modelBytes > 0
                    ? "The neural voices and their 28 voice packs."
                    : "Not installed.",
                bytes: modelBytes,
                clear: clearModel
            )
        } footer: {
            if modelBytes > 0 {
                Text("Removing this switches Studio Voices back to your device's built-in voices. You can download it again at any time.")
            }
        }
    }

    private var filesSection: some View {
        Section {
            row(
                title: "Imported PDFs",
                detail: pdfBytes > 0
                    ? "Kept so a speech can be shown on its original page."
                    : "None.",
                bytes: pdfBytes,
                clear: clearPDFsAction
            )
            row(
                title: "Prepared audio",
                detail: preparedBytes > 0
                    ? "Documents rendered ahead so they play with the screen off."
                    : "None.",
                bytes: preparedBytes,
                clear: clearPreparedAction
            )
        } footer: {
            Text("Clearing either of these loses no text — a PDF only needs re-importing to show pages again, and prepared audio can be re-rendered.")
        }
    }

    var body: some View {
        List {
            modelSection
            filesSection
        }
        .navigationTitle("Storage")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: refresh)
        .alert("Remove the voice model?", isPresented: $confirmingModelRemoval) {
            Button("Remove", role: .destructive) {
                installer.removeAll()
                refresh()
            }
            Button("Keep", role: .cancel) {}
        } message: {
            Text("This frees \(StudioVoiceInstaller.formatted(bytes: modelBytes)). Downloading it again needs Wi-Fi and a few minutes.")
        }
    }

    @ViewBuilder
    private func row(
        title: LocalizedStringKey,
        detail: LocalizedStringKey,
        bytes: Int64,
        clear: (@MainActor @Sendable () -> Void)?
    ) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text(StudioVoiceInstaller.formatted(bytes: bytes))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(bytes > 0 ? .primary : .secondary)
                if let clear {
                    Button("Clear", role: .destructive, action: clear)
                        .font(.caption)
                }
            }
        }
    }

    private func refresh() {
        modelBytes = StudioVoiceStore.installedBytes
        pdfBytes = PDFStore.totalBytes
        preparedBytes = PreparedAudioStore.totalBytes
    }

    /// Clears every kept PDF, including ones whose speech still exists.
    ///
    /// That is what the button says and what the footer warns about: the text
    /// survives, page view stops working until the document is imported
    /// again. Pruning only orphans would free almost nothing, since orphans
    /// are already removed when a speech is deleted.
    private func clearPDFs() {
        PDFStore.prune(keeping: [])
        refresh()
    }

    private func clearPrepared() {
        PreparedAudioStore.removeAll()
        refresh()
    }
}
