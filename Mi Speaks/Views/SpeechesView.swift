//
//  SpeechesView.swift
//  Mi Speaks
//
//  Created by blaine on 7/28/23.
//
//  The library. Each row says what is kept for its document — the original
//  PDF, prepared Studio audio, a copy on Apple Watch — and its context menu
//  manages all three, with their sizes, so none of it has to be hunted for in
//  Settings.
//

import SwiftUI

struct SpeechesView: View {

    @EnvironmentObject
    private var speechesManager: SpeechesManager

    @EnvironmentObject
    private var entitlementManager: EntitlementManager

    @EnvironmentObject
    private var purchaseManager: PurchaseManager

    @StateObject var spek: SpeakEasy

    @Binding var speechSelected: Bool
    @Binding var editText: Bool

    /// The document being prepared right now, for its row.
    var preparation: (id: UUID, phase: DocumentPreparer.Phase)? = nil
    /// Open a document and prepare it. The reader owns preparation, and
    /// rendering needs the app in front, so it happens there, in view.
    var onPrepare: (UUID) -> Void = { _ in }
    var onStopPreparing: () -> Void = {}
    /// A document's text, PDF or prepared audio changed from here.
    var onDocumentChanged: (UUID) -> Void = { _ in }

    @Environment(\.dismiss) var dismiss

    @ObservedObject private var watch = WatchSyncStatus.shared
    @AppStorage(SpeakEasy.selectedVoiceDefaultsKey) private var selectedVoice: String = ""

    /// Presented from here rather than handed back to ContentView: dismissing
    /// this sheet and asking the parent to open another one across the
    /// transition is what leaves SwiftUI on a blank window-locking sheet.
    @State private var showPremiumSheet = false

    @State private var details: [UUID: LibraryDetails] = [:]
    @State private var attachingID: UUID?
    @State private var showAttach = false
    @State private var mismatch: PDFMismatch?
    @State private var attachFailed = false
    @State private var pendingRemoval: Removal?

    struct PDFMismatch: Identifiable {
        let id: UUID
        let data: Data
        let imported: PDFImporter.Result
    }

    enum Removal: Identifiable {
        case prepared(UUID, bytes: Int64)
        case pdf(UUID)

        var id: String {
            switch self {
            case let .prepared(id, _): return "prepared-\(id)"
            case let .pdf(id): return "pdf-\(id)"
            }
        }
    }

    /// Free keeps a small library; Premium is unlimited.
    private var canSaveAnother: Bool {
        FreeTier.canSaveSpeech(
            currentCount: speechesManager.speeches.count,
            hasPremium: entitlementManager.hasPremium
        )
    }

    private var remainingSlots: Int? {
        FreeTier.remainingSpeechSlots(
            currentCount: speechesManager.speeches.count,
            hasPremium: entitlementManager.hasPremium
        )
    }

    private var canPrepare: Bool {
        StudioVoiceSettings.canUse(voice: selectedVoice, hasPremium: entitlementManager.hasPremium)
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(speechesManager.speeches) { speech in
                    row(speech)
                }
                if let remainingSlots {
                    freeTierSection(remainingSlots)
                }
            }
            .accessibilityIdentifier("library.list")
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink {
                        StorageSettingsView()
                    } label: {
                        Label("Storage", systemImage: "internaldrive")
                    }
                    .accessibilityIdentifier("library.storage")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        addSpeech()
                    } label: {
                        Label("New Speech", systemImage: canSaveAnother ? "plus" : "crown.fill")
                    }
                    .accessibilityIdentifier("library.new")
                }
            }
        }
        .sheet(isPresented: $showPremiumSheet) {
            PremiumView()
                .environmentObject(entitlementManager)
                .environmentObject(purchaseManager)
        }
        .fileImporter(isPresented: $showAttach, allowedContentTypes: [.pdf]) { result in
            guard let id = attachingID else { return }
            attachingID = nil
            if case let .success(url) = result { attach(url, to: id) }
        }
        .alert(
            "That PDF doesn't match this document",
            isPresented: Binding(get: { mismatch != nil }, set: { if !$0 { mismatch = nil } }),
            presenting: mismatch
        ) { mismatch in
            Button("Use the PDF's text") { adopt(mismatch) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Page view highlights the spoken word by its position in the text, so the text has to be the one this PDF produces. This speech has been edited, or came from a different file.\n\nUsing the PDF's text replaces what's saved here.")
        }
        .alert("Couldn't read that PDF", isPresented: $attachFailed) {
            Button("OK", role: .cancel) {}
        }
        .confirmationDialog(
            removalTitle,
            isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
            titleVisibility: .visible,
            presenting: pendingRemoval
        ) { removal in
            Button("Remove", role: .destructive) { remove(removal) }
        } message: { removal in
            switch removal {
            case .prepared:
                Text("Preparing it again takes a while with Mi Speaks open. The copy on Apple Watch is kept.")
            case .pdf:
                Text("The text is kept. Page view and chapters come back when you attach the PDF again.")
            }
        }
        .onAppear {
            speechesManager.restore()
        }
        .task(id: detailsKey) {
            await reloadDetails()
        }
    }

    // MARK: - Rows

    private func row(_ speech: Speech) -> some View {
        Button {
            open(speech)
        } label: {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title(for: speech.id))
                        .lineLimit(1)
                        .font(.title3)
                        .foregroundStyle(.primary)
                    statusLine(for: speech.id)
                }
                Spacer(minLength: 8)
                Text("\(speech.playbackPercentage)%")
                    .font(.title3.monospacedDigit())
                    .foregroundStyle(.primary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("library.row.\(speech.id.uuidString)")
        .swipeActions {
            Button(role: .destructive) {
                speechesManager.remove(id: speech.id)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .contextMenu {
            menu(for: speech)
        }
    }

    @ViewBuilder
    private func statusLine(for id: UUID) -> some View {
        let detail = details[id]
        let watchItem = watch.isWatchAvailable ? watch.items[id] : nil
        let preparing = preparation?.id == id ? preparation?.phase : nil
        let hasPrepared = detail?.prepared != nil || preparing.map(Self.isActive) == true
        if detail?.hasPDF == true || hasPrepared || watchItem.map(Self.isShown) == true {
            HStack(spacing: 10) {
                if detail?.hasPDF == true {
                    Label("PDF", systemImage: "doc.richtext")
                }
                if let preparing, Self.isActive(preparing) {
                    Label(Self.preparationText(preparing), systemImage: "waveform")
                } else if let prepared = detail?.prepared {
                    if prepared.isComplete {
                        Label(prepared.voiceName, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Label("\(prepared.done) of \(prepared.total)", systemImage: "waveform")
                    }
                }
                if let watchItem, Self.isShown(watchItem) {
                    let status = WatchSyncText.describe(watchItem, reachable: watch.isReachable)
                    Label(status.text, systemImage: status.icon)
                        .foregroundStyle(status.isProblem ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                }
            }
            .labelStyle(.titleAndIcon)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
    }

    private static func isActive(_ phase: DocumentPreparer.Phase) -> Bool {
        switch phase {
        case .preparing, .paused, .failed: return true
        case .idle, .finished: return false
        }
    }

    private static func isShown(_ item: WatchSyncStatus.Item) -> Bool {
        if case .stopped = item.phase { return false }
        return true
    }

    private static func preparationText(_ phase: DocumentPreparer.Phase) -> String {
        switch phase {
        case let .preparing(done, total):
            return String(localized: "Preparing \(done) of \(total)")
        case let .paused(done, total):
            return String(localized: "Paused at \(done) of \(total)")
        case .failed:
            return String(localized: "Preparing failed")
        case .idle, .finished:
            return ""
        }
    }

    // MARK: - Context menu

    @ViewBuilder
    private func menu(for speech: Speech) -> some View {
        let id = speech.id
        let detail = details[id]
        let preparing = preparation?.id == id ? preparation?.phase : nil
        let isPreparing: Bool = {
            if case .preparing = preparing { return true }
            return false
        }()

        // What is kept, and how big it is.
        Section {
            if let prepared = detail?.prepared {
                if prepared.isComplete {
                    Label(
                        "Prepared in \(prepared.voiceName) · \(StudioVoiceInstaller.formatted(bytes: prepared.bytes))",
                        systemImage: "checkmark.circle"
                    )
                } else {
                    Label(
                        "Prepared \(prepared.done) of \(prepared.total) · \(StudioVoiceInstaller.formatted(bytes: prepared.bytes))",
                        systemImage: "waveform"
                    )
                }
            } else if !isPreparing {
                Label("Not prepared", systemImage: "waveform")
            }
            if let preparing, Self.isActive(preparing) {
                Label(Self.preparationText(preparing), systemImage: "hourglass")
            }
            if let detail, detail.hasPDF {
                Label("PDF · \(StudioVoiceInstaller.formatted(bytes: detail.pdfBytes))", systemImage: "doc.richtext")
            }
            if watch.isWatchAvailable {
                if let item = watch.items[id], Self.isShown(item) {
                    let status = WatchSyncText.describe(item, reachable: watch.isReachable, withSize: true)
                    Label(status.text, systemImage: status.icon)
                } else {
                    Label("Not on Apple Watch", systemImage: "applewatch.slash")
                }
            }
        }

        Section("Prepared Audio") {
            if isPreparing {
                Button("Stop Preparing", systemImage: "stop.circle") {
                    onStopPreparing()
                }
            } else if detail?.prepared?.isComplete != true, !SpeechText.of(id).isEmpty {
                if canPrepare {
                    Button(
                        detail?.prepared == nil ? "Prepare Full Document" : "Resume Preparing",
                        systemImage: "square.and.arrow.down.on.square"
                    ) {
                        prepare(speech)
                    }
                } else {
                    Label("Choose a Studio voice to prepare", systemImage: "info.circle")
                }
            }
            if let prepared = detail?.prepared, !isPreparing {
                Button("Remove Prepared Audio", systemImage: "trash", role: .destructive) {
                    pendingRemoval = .prepared(id, bytes: prepared.bytes)
                }
            }
        }

        Section("PDF") {
            if detail?.hasPDF == true {
                Button("Remove PDF", systemImage: "doc.badge.ellipsis", role: .destructive) {
                    pendingRemoval = .pdf(id)
                }
            } else {
                Button("Attach PDF…", systemImage: "doc.badge.plus") {
                    attachingID = id
                    showAttach = true
                }
            }
        }

        if watch.isWatchAvailable {
            Section("Apple Watch") {
                watchActions(for: id, prepared: detail?.prepared)
            }
        }

        Section {
            Button("Delete", systemImage: "trash", role: .destructive) {
                speechesManager.remove(id: id)
            }
        }
    }

    @ViewBuilder
    private func watchActions(for id: UUID, prepared: PreparedAudioStore.Summary?) -> some View {
        switch watch.items[id]?.phase {
        case .packing, .sending:
            Button("Stop Sending", systemImage: "stop.circle") {
                WatchStudioSync.shared.stop(speechID: id)
            }
        case .onWatch:
            Button("Remove from Apple Watch", systemImage: "applewatch.slash", role: .destructive) {
                WatchStudioSync.shared.removeFromWatch(speechID: id)
            }
        case .removing:
            Label("Removing…", systemImage: "hourglass")
        case .failed:
            Button("Try Again", systemImage: "arrow.clockwise") {
                WatchStudioSync.shared.send(speechID: id)
            }
        case .stopped, nil:
            if prepared?.isComplete == true {
                Button("Send to Apple Watch", systemImage: "applewatch") {
                    WatchStudioSync.shared.send(speechID: id)
                }
            } else {
                Label("Prepare it to send it", systemImage: "info.circle")
            }
        }
    }

    // MARK: - Actions

    private func addSpeech() {
        guard canSaveAnother else {
            showPremiumSheet = true
            return
        }
        let newSpeech = speechesManager.add(speech: "")
        spek.speech = ""
        spek.speechId = newSpeech.id
        spek.playbackPosition = 0
        // Force editor mode for new speeches
        editText = true
        speechSelected = false
        dismiss()
    }

    private func open(_ speech: Speech) {
        let speechText = SpeechText.of(speech.id)

        // Always refresh, even if selecting the same speech
        spek.speechId = speech.id
        spek.playbackPosition = speech.playbackPosition

        if spek.speech == speechText {
            // Same speech - force refresh by rebuilding
            spek.speech = speechText
            spek.setup()
            spek.stop()
        } else {
            spek.speech = speechText
        }

        // Show selected speech in reader mode
        editText = false
        speechSelected = true
        dismiss()
    }

    private func prepare(_ speech: Speech) {
        onPrepare(speech.id)
        if speech.id == spek.speechId {
            dismiss()
        } else {
            open(speech)
        }
    }

    private func attach(_ url: URL, to id: UUID) {
        guard let picked = Preparations().pdfImportWithBytes(file: url) else {
            attachFailed = true
            return
        }
        guard picked.result.text == SpeechText.of(id) else {
            mismatch = PDFMismatch(id: id, data: picked.data, imported: picked.result)
            return
        }
        try? PDFStore.save(data: picked.data, structure: picked.result.structure, for: id)
        changed(id)
    }

    /// Take the PDF's text as well, which is what keeps page-view highlighting
    /// in the right place.
    private func adopt(_ mismatch: PDFMismatch) {
        speechesManager.update(id: mismatch.id, speech: mismatch.imported.text)
        try? PDFStore.save(data: mismatch.data, structure: mismatch.imported.structure, for: mismatch.id)
        changed(mismatch.id)
    }

    private var removalTitle: LocalizedStringKey {
        switch pendingRemoval {
        case let .prepared(_, bytes):
            return "Remove \(StudioVoiceInstaller.formatted(bytes: bytes)) of prepared audio?"
        case .pdf:
            return "Remove the PDF?"
        case nil:
            return ""
        }
    }

    private func remove(_ removal: Removal) {
        switch removal {
        case let .prepared(id, _):
            PreparedAudioStore.removeAll(for: id)
            changed(id)
        case let .pdf(id):
            PDFStore.remove(for: id)
            changed(id)
        }
    }

    private func changed(_ id: UUID) {
        onDocumentChanged(id)
        Task { await reloadDetails() }
    }

    // MARK: - Details

    /// Reloaded when the library, the voice or a preparation's progress
    /// changes — not on every progress tick.
    private var detailsKey: String {
        let ids = speechesManager.speeches.map(\.id.uuidString).joined(separator: ",")
        var phase = ""
        if let preparation {
            switch preparation.phase {
            case .finished: phase = "finished"
            case .paused: phase = "paused"
            case .failed: phase = "failed"
            case .idle: phase = "idle"
            case .preparing: phase = "preparing"
            }
            phase += preparation.id.uuidString
        }
        return "\(ids)|\(selectedVoice)|\(phase)"
    }

    private func reloadDetails() async {
        let ids = speechesManager.speeches.map(\.id)
        let voice = selectedVoice
        details = await Task.detached(priority: .utility) {
            var result: [UUID: LibraryDetails] = [:]
            for id in ids {
                result[id] = LibraryDetails.load(id: id, preferredVoice: voice)
            }
            return result
        }.value
    }

    private func title(for id: UUID) -> String {
        let text = SpeechText.of(id).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return String(localized: "Empty Speech") }
        return text.count > 30 ? String(text.prefix(30)) + "..." : text
    }

    private func freeTierSection(_ remainingSlots: Int) -> some View {
        Section {
            Button {
                showPremiumSheet = true
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    if remainingSlots == 0 {
                        Text("Your free library is full")
                            .font(.subheadline.weight(.semibold))
                    } else {
                        Text("\(remainingSlots) of \(FreeTier.savedSpeechLimit) free saves left")
                            .font(.subheadline.weight(.semibold))
                    }
                    Text("Premium keeps an unlimited library, in sync across your devices.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("library.freeSlotsButton")
        }
    }
}

/// A saved speech's text.
enum SpeechText {
    static func of(_ id: UUID) -> String {
        ADadta.shared.string("Mi-Speaks-Speech-" + id.uuidString) ?? ""
    }
}

/// What the library shows about what is kept for a document.
struct LibraryDetails: Equatable, Sendable {
    var pdfBytes: Int64
    /// The most complete preparation, if any.
    var prepared: PreparedAudioStore.Summary?

    var hasPDF: Bool { pdfBytes > 0 }

    /// Reads the disk and parses the text: call off the main thread.
    static func load(id: UUID, preferredVoice: String?) -> LibraryDetails {
        LibraryDetails(
            pdfBytes: PDFStore.bytes(for: id),
            prepared: PreparedAudioStore.summaries(
                speechID: id, text: SpeechText.of(id), preferredVoice: preferredVoice
            ).first
        )
    }
}

/// Words for a document's Apple Watch state.
enum WatchSyncText {
    static func describe(
        _ item: WatchSyncStatus.Item, reachable: Bool, withSize: Bool = false
    ) -> (text: String, icon: String, isProblem: Bool) {
        switch item.phase {
        case let .packing(fraction):
            return (String(localized: "Getting ready for Apple Watch · \(percent(fraction))"), "applewatch", false)
        case let .sending(fraction):
            if fraction <= 0, !reachable {
                return (String(localized: "Waiting for Apple Watch"), "applewatch", false)
            }
            return (String(localized: "Sending to Apple Watch · \(percent(fraction))"), "applewatch.radiowaves.left.and.right", false)
        case .onWatch:
            if withSize, let bytes = item.bytes {
                return (String(localized: "On Apple Watch · \(StudioVoiceInstaller.formatted(bytes: Int64(bytes)))"), "applewatch", false)
            }
            return (String(localized: "On Apple Watch"), "applewatch", false)
        case .removing:
            return (String(localized: "Removing from Apple Watch"), "applewatch.slash", false)
        case let .failed(message):
            return withSize
                ? (String(localized: "Apple Watch: \(message)"), "exclamationmark.triangle", true)
                : (String(localized: "Apple Watch sync failed"), "exclamationmark.triangle", true)
        case .stopped:
            return (String(localized: "Not on Apple Watch"), "applewatch.slash", false)
        }
    }

    private static func percent(_ fraction: Double) -> String {
        (min(max(fraction, 0), 1)).formatted(.percent.precision(.fractionLength(0)))
    }
}
