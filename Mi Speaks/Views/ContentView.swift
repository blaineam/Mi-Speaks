//
//  ContentView.swift
//  Mi Speaks
//
//  Created by Blaine Miller on 7/15/23.
//

import SwiftUI
import PhotosUI
import Combine
import AVFoundation
import MillerSuite

/// Shown in the voice status strip when the Studio voice data failed to load.
///
/// Lives in the strip rather than under the title because that top slot is one
/// the user has explicitly objected to — five status rows used to stack there
/// and shove the document down. The strip is where voice status was
/// deliberately consolidated, it is above the transport and in reach in every
/// mode, and it already carries an orange warning of exactly this shape for
/// prepared audio running out.
///
/// First in the strip's order on purpose: "preparing…" and "ran out" both
/// assume the voice data is fine, and it isn't.
struct SpeechDataProblemRow: View {
    let detail: String
    @State private var showingDetail = false

    var body: some View {
        Button {
            showingDetail.toggle()
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Some words may be missing")
                        .bold()
                    Text("Mi Speaks could not load its pronunciation data, so Studio Voices may skip or mispronounce words. Try reopening Mi Speaks; if that does not help, reinstalling it will.")
                        .fixedSize(horizontal: false, vertical: true)
                    if showingDetail {
                        // English and technical on purpose: this is the line
                        // someone pastes into a support email.
                        Text(detail)
                            .font(.caption2.monospaced())
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            .foregroundStyle(.orange)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows the technical detail")
    }
}

/// How the reader divides its canvas. Decided from the size the view is given
/// (not the size class: the Duo inner panel, a Mac window and an iPad in Split
/// View all report `.regular`). Wide canvases get the controls on the left and
/// the reader on the right; everything else keeps the stacked phone layout.
enum PlayLayout {
    static func isWide(_ size: CGSize) -> Bool {
        size.width >= size.height * 1.25 && size.height >= 400 && size.width >= 600
    }
}

struct ContentView: View {
    @Environment(\.scenePhase) var scenePhase
    
    @EnvironmentObject
    private var entitlementManager: EntitlementManager
    
    @EnvironmentObject
    private var purchaseManager: PurchaseManager
    
    @EnvironmentObject
    private var speechesManager: SpeechesManager
    
    @StateObject var spek: SpeakEasy = SpeakEasy.shared

    @ObservedObject private var router = AppRouter.shared

    @FocusState private var focused: Bool
    var prep: Preparations = Preparations()
    @State private var selectedItems = [PhotosPickerItem]()
    @State private var selectedImages = [Image]()
    @State var showHelp = false
    @State var openFile = false
    @State var speechesView = false
    @State var editText = false
    @State var showPremium = false
    @State var didStartEditing = false
    @State var speechSelected = false
    @State var cursorPosition = 0
    @State var textHeight = 0
    @State var showCancelExportAlert = false
    @State private var uiTextView: UITextView?
    @State private var cachedVoiceNames: [String] = []
    @State private var showVoicePicker = false
    @State private var showVoiceGuide = false
    /// Page view is only offered when the current speech came from a PDF we
    /// still hold, which is what `PDFStore` provides.
    @State private var pdfStructure: PDFStructure?
    @State private var showPageView = false
    @State private var showChapters = false
    @State private var pdfJumpToken = 0
    @State private var pdfJumpTarget: Int?
    /// Attaching the original PDF to a speech that was imported before the app
    /// kept documents. Those speeches can never show page view or chapters
    /// otherwise — the structure is derived from the PDF, and the PDF is gone.
    @State private var attachPDF = false
    /// A picked PDF whose text does not match this speech. Held so the reader
    /// can be told, and offered the one thing that would make it work.
    @State private var mismatchedPDF: (data: Data, imported: PDFImporter.Result)?
    @State private var showPDFMismatch = false
    @StateObject private var preparer = DocumentPreparer()
    /// Asked for from the library for a document that wasn't open yet.
    @State private var pendingPrepareID: UUID?
    /// Also held here, not just in the picker: the reader has to be able to say
    /// that the chosen voice isn't downloaded, and to fetch it.
    @StateObject private var installer = StudioVoiceInstaller()
    /// True while this device has nothing but Compact voices in the user's
    /// language — the state in which the app sounds its worst.
    @State private var needsBetterVoice = false
    /// Lets the banner be dismissed for good without installing anything.
    @AppStorage("MiSpeaks.didDismissVoiceQualityBanner") private var didDismissVoiceBanner = false
    @AppStorage(SpeakEasy.selectedVoiceDefaultsKey) private var selectedVoiceName: String = ""
    @SceneStorage("ContentView.playbackPosition") private var savedPlaybackPosition: Int = 0
    @SceneStorage("ContentView.currentSpeechId") private var savedSpeechId: String = ""
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// A phone on its side. Everything in the chrome was sized for portrait —
    /// a 75pt logo header plus two rows of large controls — which left a
    /// landscape iPhone a sliver of text, and the text drew under the controls.
    private var isCompactHeight: Bool { verticalSizeClass == .compact }

    /// Wide canvases (Duo inner panel, iPad landscape, Mac window) get two
    /// columns: controls on the left, reading on the right. Decided from the
    /// size the view is given, not the size class.
    var body: some View {
        GeometryReader { geo in
            Group {
                if PlayLayout.isWide(geo.size) {
                    wideLayout
                } else {
                    stackedLayout
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .onChange(of: preparer.phase) { _, phase in
            // Prepared now, by whatever route: the offer has been taken up.
            guard case .finished = phase else { return }
            spek.studioFallback = nil
            // A whole document in a Studio voice: the watch can read it too.
            // Only saved speeches — the watch has no way to open anything else.
            if speechesManager.find(id: spek.speechId) != nil {
                WatchStudioSync.shared.documentPrepared(
                    speechID: spek.speechId, text: spek.speech, voice: selectedVoiceName
                )
            }
        }
        .onAppear {
            rememberSystemVoice(selectedVoiceName)
            // Verify entitlements against StoreKit on launch
            Task {
                await entitlementManager.verifyEntitlements()
            }

            // Fetch voices only on appear, not continuously
            spek.fetchPersonalVoices()

            // A device with nothing but Compact voices makes the app sound
            // its worst on the one run that decides whether the user stays.
            // Surfaced as an inline banner rather than an auto-presented
            // sheet: presenting a sheet from a timer during onAppear, next to
            // this view's other five sheet modifiers, wedges SwiftUI on a
            // blank window-locking sheet. The banner also keeps nudging until
            // it is acted on, instead of firing once into a first run.
            refreshVoiceQualityBanner()

            // Cache voice names once to prevent picker from scrolling during updates
            // Wait a moment for voices to load
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                cachedVoiceNames = spek.voiceNames
                // Set default voice if not already set
                if selectedVoiceName.isEmpty && !cachedVoiceNames.isEmpty {
                    selectedVoiceName = cachedVoiceNames.first ?? ""
                }
            }
        }
        .onChange(of: spek.voiceNames) { _, newVoices in
            // Update cached voices when they change
            if !newVoices.isEmpty {
                cachedVoiceNames = newVoices
            }
            refreshVoiceQualityBanner()
        }
        .onChange(of: selectedVoiceName) { _, newName in
            // Instant: mid-speech, the current sentence restarts in the new
            // voice (also fires when the Set Voice intent writes defaults).
            spek.cloudVoiceProblem = nil
            spek.applyVoiceChange(named: newName)
            rememberSystemVoice(newName)
            // Preparation is per voice: a "Ready" for the previous voice would
            // be a lie about this one. A run in progress is left to finish.
            if !preparer.isRunning { preparer.reset() }
        }
        .task(id: "\(spek.speechId.uuidString)|\(selectedVoiceName)|\(spek.speech.utf16.count)") {
            // Say what is already prepared on disk. Debounced, because the
            // text length changes on every keystroke in the editor.
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            preparer.restore(speechID: spek.speechId, text: spek.speech, voice: selectedVoiceName)
        }
        .task(id: selectedVoiceName) {
            // Warm the Studio engine as soon as we know the selected voice, not
            // on the first tap of Play.
            //
            // Warm-up only ever ran from applyVoiceChange, so it happened when
            // the user CHANGED voice. Launch the app with a Studio voice already
            // selected — which is everyone, after the first time — and nothing
            // was warm: the first Play paid for a 310 MB weight load, a 12 MB
            // lexicon parse, a 2.6 MB dictionary parse and the Metal kernel
            // compile, all before the first sentence could even start
            // rendering. That is the "really slow to start reading" the user
            // hit, and none of it needs to be on that tap.
            spek.prepareStudioVoiceIfNeeded(selectedVoiceName)
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                // Re-verify entitlements against StoreKit on every activation
                // to prevent tampering with the cached UserDefaults boolean
                Task {
                    await entitlementManager.verifyEntitlements()
                }
                Task { await MiSpeaksSuite.shared.refresh() }

                // PDFs shared from another app arrive as files and open like
                // one picked from Files — page view, highlighting, chapters —
                // rather than as extracted text. The last one opens.
                let sharedPDFs = SharedPDFInbox.take()
                for pdf in sharedPDFs {
                    importPDF(from: pdf)
                    SharedPDFInbox.discard(pdf)
                }
                if !sharedPDFs.isEmpty {
                    // Open to read, not to type.
                    spek.stop()
                    editText = false
                    focused = false
                }

                let queuedSpeeches = spek.processSpeechQueue()
                if !queuedSpeeches.isEmpty {
                    // Every queued item is saved while there is room; the
                    // last one opens in the reader at full length. Free users
                    // get the whole document — the old path truncated it to
                    // 254 characters and opened the paywall instead.
                    var lastSpeech: Speech? = nil
                    for speech in queuedSpeeches {
                        guard FreeTier.canSaveSpeech(
                            currentCount: speechesManager.speeches.count,
                            hasPremium: entitlementManager.hasPremium
                        ) else { break }
                        lastSpeech = self.speechesManager.add(speech: speech)
                    }

                    spek.speech = queuedSpeeches.last!
                    if let lastSpeech {
                        self.speechesManager.selectedSpeach = self.speechesManager.find(id: lastSpeech.id)
                        spek.playbackPosition = lastSpeech.playbackPosition
                        spek.speechId = lastSpeech.id
                    } else {
                        // Library full on the free tier: still read it, just
                        // unsaved. Nudge toward Premium for the library.
                        spek.playbackPosition = 0
                        presentLibraryFullPaywall()
                    }
                    cursorPosition = spek.playbackPosition
                    // Force refresh reader view with imported speech
                    spek.setup()
                    spek.stop()
                    // Ensure we're in reader mode for imported speech
                    self.editText = false
                } else if spek.playbackPosition > 0 && editText {
                    // If returning to editor mode with existing progress, ensure cursor is at correct position
                    cursorPosition = spek.playbackPosition
                }
            } else if newPhase == .inactive {
            } else if newPhase == .background {
            }
        }
        .sheet(isPresented: $showPremium, content: {
            PremiumView().environmentObject(self.entitlementManager).environmentObject(self.purchaseManager)
        })
        .modifier(PlansOfferHost(libraryIsOpen: speechesView, isBusy: spek.isSpeaking || spek.isPaused || spek.isExporting,
                                 entitlements: entitlementManager, purchases: purchaseManager))
        .sheet(isPresented: $speechesView, content: {
            SpeechesView(
                spek: spek, speechSelected: $speechSelected, editText: $editText,
                preparation: preparer.phase == .idle ? nil : (spek.speechId, preparer.phase),
                onPrepare: { id in
                    if id == spek.speechId {
                        startPreparing()
                    } else {
                        // Started once the document is open; opening resets
                        // the preparer.
                        pendingPrepareID = id
                    }
                },
                onStopPreparing: { preparer.cancel() },
                onDocumentChanged: documentChanged
            )
                .environmentObject(self.speechesManager)
                .environmentObject(self.entitlementManager)
                .environmentObject(self.purchaseManager)
        })
        .onChange(of: speechesView) { _, isShowing in
            // When sheet is dismissed after creating/selecting a speech
            if !isShowing {
                // If we're in edit mode after dismissing, mark as editing
                if editText {
                    didStartEditing = true
                }
            }
        }
        .onChange(of: pdfStructure, initial: true) { _, structure in
            // The lock screen's skip buttons and title use exactly the chapters
            // the chapter menu lists — a lock screen that disagreed with the
            // menu about what the chapters are was the bug.
            spek.setChapters(
                (structure?.chapters ?? []).map { (title: $0.title, location: $0.location) }
            )
        }
        .onChange(of: entitlementManager.hasPremium) { _, hasPremium in
            if hasPremium {
                showPremium = false
            }
        }
        .sheet(isPresented: $showHelp, content: {
            HelpView().environmentObject(self.entitlementManager).environmentObject(self.purchaseManager)
        })
        .sheet(isPresented: $showChapters) {
            if let pdfStructure {
                ChapterListView(structure: pdfStructure) { chapter in
                    // Move the reader AND the page view to the chapter.
                    spek.playbackPosition = chapter.location
                    // And the slider and its percentage, which otherwise stayed
                    // where they were until playback next moved them.
                    if spek.totalCharacters > 0 {
                        spek.sliderPosition = Float(chapter.location) / Float(spek.totalCharacters)
                    }
                    cursorPosition = chapter.location
                    spek.currentSentenceIndex = spek.findSentenceIndex(for: chapter.location)
                    spek.updateVisibleSentences()
                    pdfJumpTarget = chapter.location
                    pdfJumpToken += 1
                    showChapters = false
                }
            }
        }
        .sheet(isPresented: $showVoiceGuide) {
            VoiceQualityGuideView()
        }
        .sheet(isPresented: $showVoicePicker) {
            VoicePickerView(spek: spek, selectedVoice: $selectedVoiceName)
                .environmentObject(self.entitlementManager)
        }
        .alert(isPresented: $spek.isShowingSpeakingErrorAlert) {
            Alert(title: Text(spek.errorDescription ?? String(localized: "An unknown error occurred, try again later. If the issue persists email support@millers.cloud")))
        }
        .alert("Cancel Export?", isPresented: $showCancelExportAlert) {
            Button("Continue Export", role: .cancel) { }
            Button("Cancel", role: .destructive) {
                spek.cancelExport()
            }
        } message: {
            Text("Are you sure you want to cancel the audio export?")
        }
        .fileImporter(
            isPresented: $attachPDF,
            allowedContentTypes: [.pdf],
            allowsMultipleSelection: false
        ) { result in
            guard case let .success(urls) = result, let source = urls.first else { return }
            attachPDF(from: source)
        }
        .alert("That PDF doesn't match this document", isPresented: $showPDFMismatch) {
            Button("Use the PDF's text") { adoptMismatchedPDF() }
            Button("Cancel", role: .cancel) { mismatchedPDF = nil }
        } message: {
            Text("Page view highlights the spoken word by its position in the text, so the text has to be the one this PDF produces. This speech has been edited, or came from a different file.\n\nUsing the PDF's text replaces what's saved here.")
        }
        .fileImporter( isPresented: $openFile, allowedContentTypes: [.pdf], allowsMultipleSelection: false, onCompletion: {
            (result) in
            switch result {
            case .success(let url):
                guard let source = url.first else { return }
                importPDF(from: source)
            case .failure(let error):
                Swift.print(error)
            }
        })
        .onChange(of: selectedItems) {
            Task {
                var accumulatedText = ""
                for item in selectedItems {
                    let recognized: String = await withCheckedContinuation { continuation in
                        Task {
                            if let data = try? await item.loadTransferable(type: Data.self), let uiImage = UIImage(data: data), let image = uiImage.cgImage {
                                prep.image(image) { text in
                                    continuation.resume(returning: text)
                                }
                            } else {
                                continuation.resume(returning: "")
                            }
                        }
                    }
                    accumulatedText += recognized
                }

                await MainActor.run {
                    // Full OCR result, no truncation.
                    spek.speech = accumulatedText
                    spek.playbackPosition = 0
                    cursorPosition = 0
                    spek.setup()
                    editText = true
                    focused = true
                    saveImportedSpeech(spek.speech)
                }
            }
        }
        .onChange(of: spek.speechId) { _, id in
            pdfStructure = PDFStore.structure(for: id)
            if pdfStructure == nil { showPageView = false }
            // Preparation belongs to the document it was started on, and so
            // does an offer to prepare it.
            preparer.reset()
            spek.studioFallback = nil
            if pendingPrepareID == id {
                pendingPrepareID = nil
                // After this update, so spek.speech is the new document's.
                DispatchQueue.main.async { startPreparing() }
            }
        }
        .onChange(of: spek.speech) { _, newSpeech in
            self.speechesView = false

            if self.speechSelected && !self.editText {
                // Only switch to reader mode if:
                // 1. A speech was selected from saved list (speechSelected = true)
                // 2. AND we're not currently in edit mode (editText = false)
                self.speechSelected = false
                // Update cursor position to match playback position when speech is selected
                cursorPosition = spek.playbackPosition
                spek.setup()
                spek.stop()
            } else if currentSpeechIsSaved && !didStartEditing {
                // Only update saved speech if user is not actively typing.
                // Gated on library membership rather than the entitlement:
                // update(id:speech:) ADDS when the id is unknown, so calling
                // it unconditionally would grow a free library without limit.
                speechesManager.update(id: spek.speechId, speech: newSpeech)
            }

            // Don't rebuild while actively editing to prevent interruptions
            // Changes will be synced when switching modes or playing
        }
        .onReceive(router.$pendingSpeechID) { pendingID in
            guard let pendingID else { return }
            let autoplay = router.pendingAutoplay
            router.clearPending()
            // Deep link / Spotlight: load the speech ready to play
            if spek.load(speechID: pendingID) {
                speechesManager.selectedSpeach = speechesManager.find(id: pendingID)
                savedSpeechId = pendingID.uuidString
                cursorPosition = spek.playbackPosition
                editText = false
                speechSelected = false
                if autoplay {
                    spek.speak(selectedVoiceName)
                }
            }
        }
        .onReceive(spek.$playbackPosition
            .debounce(for: .milliseconds(500), scheduler: RunLoop.main)
            .removeDuplicates()) { newPosition in
            // Resume position belongs to any saved speech, free or not.
            if currentSpeechIsSaved {
                speechesManager.update(id: spek.speechId, playbackPosition: newPosition)
                // Save current speech ID for restoration
                savedSpeechId = spek.speechId.uuidString
                // Feed the Resume Reading widget + Smart Stack relevance
                pushResumeWidgetSnapshot()
            }
            // Always save position for persistence
            savedPlaybackPosition = newPosition
        }
        .onReceive(spek.$isSpeaking.removeDuplicates()) { _ in
            // Transport edges (play/pause/stop) must flip the widget between
            // its read-along and resume faces immediately — position events
            // alone would leave a stale "Now Reading" sentence after a stop.
            if currentSpeechIsSaved {
                pushResumeWidgetSnapshot()
            }
        }
        .onReceive(spek.$currentWordInSentence
            .throttle(for: .milliseconds(400), scheduler: RunLoop.main, latest: true)
            .removeDuplicates()) { _ in
            // Read-along word highlight: push word ticks to the widget while
            // speaking. Throttled to ~2.5/s — close to speech cadence without
            // hammering the timeline; WidgetBridge dedupes no-op pushes, and
            // foreground reloads are budget-exempt.
            if currentSpeechIsSaved, spek.isSpeaking, !spek.isPaused {
                pushResumeWidgetSnapshot()
            }
        }
        .padding()
        .tint(.accentColor)
        .onAppear {
            #if DEBUG
            // UI tests start from their fixture, not from whatever scene state
            // an earlier test left behind — unless the test is about exactly
            // that. Synchronous, so a deep link that opens the app still wins.
            if UITestMode.isActive && !UITestMode.keepsState && !Self.didResetSceneStateForUITest {
                Self.didResetSceneStateForUITest = true
                savedSpeechId = ""
                savedPlaybackPosition = 0
            }
            #endif
            // Ensure proper initialization on app launch
            DispatchQueue.main.async {
                restorePlaybackPosition()
                // Force setup again after position is restored to recalculate everything
                spek.setup()
                
                // Give time for setup to complete before initializing views
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    initializeViews()
                }
            }
            if editText {
                focused = true
            }
            if let scene = ScreenshotMode.scene {
                stageScreenshot(scene)
            }
            #if DEBUG
            if let id = UITestMode.openSpeechID {
                // After the restore above, through the same route a deep link takes.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    AppRouter.shared.route(to: id, autoplay: false)
                }
            }
            #endif
        }
        .uiTestDisablesAnimations()
    }

    /// Gated App Store screenshot staging. Runs after the normal restore work
    /// above, which would otherwise put the previous session's position back
    /// on top of the staged one.
    private func stageScreenshot(_ scene: ScreenshotMode.Scene) {
        if ScreenshotMode.grantsPremium {
            entitlementManager.hasPremium = true
        }
        selectedVoiceName = ScreenshotMode.voice
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            switch scene {
            case .editor:
                break   // SpeakEasy.init already loaded the sample copy
            case .voices:
                showVoicePicker = true
            case .paywall:
                break   // shown by MiSpeaksApp in place of the editor
            case .page, .chapters:
                guard let book = ScreenshotMode.stageBook() else { return }
                editText = false
                didStartEditing = false
                spek.speech = book.text
                spek.speechId = ScreenshotMode.demoSpeechID
                pdfStructure = book.structure
                spek.setup()
                showPageView = true
                // Stage the reader mid-word: the page highlight is drawn from
                // the playback position and the current word's length, so
                // these two are what light up the page.
                spek.playbackPosition = book.highlight.location
                spek.currentWordInSentence = book.highlight
                if scene == .chapters {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        showChapters = true
                    }
                }
            }
        }
    }
    
    #if DEBUG
    @MainActor private static var didResetSceneStateForUITest = false
    #endif

    /// Portrait keeps the large top row; landscape matches the transport row.
    private var topRowPadding: CGFloat { isCompactHeight ? 8 : 10 }

    /// Everything the Studio voice has to say about itself, in ONE row, next to
    /// the transport — because all of it is about playback, and none of it is a
    /// primary action.
    ///
    /// These used to be five separate strips stacked under the toolbar at the
    /// top of the screen: the prepare control, the missing-pack warning, the
    /// warming-up spinner, the ran-out notice and the better-voices banner.
    /// They pushed the text down, the layout jumped by whole rows as state
    /// changed, and the prepare control in particular read as a stray link
    /// floating under the icons. At most one of them is ever worth saying, so
    /// this shows the most urgent and nothing else.
    @ViewBuilder
    private var voiceStatusStrip: some View { voiceStatus(prominentPrepare: false) }

    @ViewBuilder
    private func voiceStatus(prominentPrepare: Bool) -> some View {
        Group {
            if let problem = spek.speechDataProblem {
                SpeechDataProblemRow(detail: problem)
            } else if spek.isPreparingStudioVoice {
                Label {
                    Text("Preparing the Studio voice…")
                } icon: {
                    ProgressView().controlSize(.mini)
                }
                .foregroundStyle(.secondary)
            } else if spek.studioFallback != nil, !preparer.isRunning {
                fallbackOfferRow
            } else if spek.studioAudioRanOut {
                Label("Prepared audio ran out. Open Mi Speaks to keep listening.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            } else if let problem = spek.cloudVoiceProblem {
                CloudVoiceProblemRow(message: problem) { spek.cloudVoiceProblem = nil }
            } else if CloudVoiceID.isCloud(selectedVoiceName) {
                CloudVoiceUsageRow(
                    tag: selectedVoiceName, text: spek.speech, isSpeaking: spek.isSpeaking,
                    sentenceIndex: spek.currentSentenceIndex
                )
            } else {
                missingVoiceRow
                if StudioVoiceSettings.canUse(
                    voice: selectedVoiceName, hasPremium: entitlementManager.hasPremium
                ), !spek.speech.isEmpty {
                    offlinePrepareRow(prominent: prominentPrepare)
                }
            }
        }
        .font(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Open a PDF as a document: its full text, and the file itself for page
    /// view, highlighting and chapters. One path for a PDF picked from Files
    /// and one shared from another app, so the two can't drift apart.
    private func importPDF(from source: URL) {
        // Imported at full length for everyone — no truncation.
        let picked = prep.pdfImportWithBytes(file: source)
        let imported = picked?.result
        spek.speech = imported?.text ?? prep.pdf(file: source)
        spek.playbackPosition = 0
        cursorPosition = 0
        spek.setup()
        editText = true
        focused = true
        if !saveImportedSpeech(spek.speech) {
            // Not in the library (free tier full), but still a document of its
            // own. Keeping the previous id stored this PDF, its page view and
            // its chapters over the document that was open before.
            spek.speechId = UUID()
        }
        // Keep the document itself: rendering a page needs the real PDF, and a
        // picked URL stops being readable once the picker returns.
        //
        // Stored whether or not the library accepted the speech. It used to be
        // gated on that, so hitting the free library limit ALSO cost you page
        // view and chapter navigation for a document you were about to read —
        // two unrelated features taken away by one paywall. Orphans are
        // cleaned up by PDFStore.prune.
        if let picked {
            // Bytes, not the source URL: a picked file's security scope is
            // gone by now, so copying it would fail silently and leave page
            // view pointing at nothing.
            try? PDFStore.save(
                data: picked.data, structure: picked.result.structure, for: spek.speechId
            )
            pdfStructure = picked.result.structure
            showPageView = true
        }
    }

    /// Keep the user's system voice when they move to a Studio voice, which
    /// replaces the only voice setting: it is what listening falls back to
    /// with the screen off.
    private func rememberSystemVoice(_ name: String) {
        guard !name.isEmpty, !StudioVoice.isStudioVoice(name), !CloudVoiceID.isCloud(name) else { return }
        UserDefaults.standard.set(name, forKey: SystemFallbackVoice.preferredKey)
    }

    /// After listening fell back to a system voice, steer toward the better
    /// experience: preparing the document is what lets the Studio voice carry
    /// it with the screen off.
    @ViewBuilder
    private var fallbackOfferRow: some View {
        if let fallback = spek.studioFallback,
           let studio = StudioVoice.components(of: fallback.studio).first {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "sparkles").foregroundStyle(Color.accentColor)
                Text("With the screen off, this played in \(fallback.system). Prepare it and \(studio.displayName) will read all of it next time.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button("Prepare") {
                    spek.studioFallback = nil
                    if selectedVoiceName != fallback.studio { selectedVoiceName = fallback.studio }
                    startPreparing()
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                Button {
                    spek.studioFallback = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Dismiss")
            }
        }
    }

    /// Start — or pick up — preparing the document on screen. One place, so
    /// the initial action, Resume and Try again cannot drift apart.
    private func startPreparing() {
        preparer.prepare(
            speechID: spek.speechId,
            text: spek.speech,
            sentences: SentenceParser.parse(spek.speech).map(\.text),
            voice: selectedVoiceName
        )
    }

    /// Shown when the chosen Studio voice has no pack on this device. Silence
    /// or a silent substitution is the wrong answer to a 510 KB download.
    @ViewBuilder
    private var missingVoiceRow: some View {
        if entitlementManager.hasPremium,
           StudioVoiceSettings.isEnabled,
           StudioEngine.isAvailable,
           StudioVoiceStore.isModelInstalled,
           StudioVoice.isStudioVoice(selectedVoiceName),
           !StudioVoiceStore.isVoiceInstalled(selectedVoiceName),
           let voice = StudioVoice.components(of: selectedVoiceName).first {
            HStack(spacing: 10) {
                if installer.downloadingVoice == voice.id {
                    ProgressView().controlSize(.small)
                    Text("Downloading \(voice.displayName)…")
                        .foregroundStyle(.secondary)
                } else {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("\(voice.displayName) isn't downloaded — reading in a system voice.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Get it") { installer.installVoicePack(voice.id) }
                        .font(.caption.weight(.semibold))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Render the whole document now so it plays without the app open.
    ///
    /// Rendering is only legal while the app is foreground, so this is what
    /// makes a commute or a flight work: afterwards the buffer finds every
    /// sentence already done and needs no permission at all.
    @ViewBuilder
    private func offlinePrepareRow(prominent: Bool = false) -> some View {
        switch preparer.phase {
        case let .preparing(done, total):
            HStack(spacing: 10) {
                ProgressView(value: preparer.phase.fraction).frame(maxWidth: 120)
                Text("Preparing \(done) of \(total)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Stop") { preparer.cancel() }.font(.caption)
            }
        case let .paused(done, total):
            HStack(spacing: 8) {
                Text("Paused at \(done) of \(total).")
                    .foregroundStyle(.secondary)
                Spacer()
                // Resuming picks up from the manifest, so this costs only the
                // sentences that are actually left.
                Button("Resume") { startPreparing() }
                    .font(.caption.weight(.semibold))
            }
        case .finished:
            Label("Ready — plays with the screen off", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case let .failed(message):
            // A failure with no way out was a dead end: the row said what went
            // wrong and then offered nothing, and the only escape was to change
            // documents and come back.
            HStack(spacing: 8) {
                Text(message)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
                Spacer()
                Button("Try again") { startPreparing() }
                    .font(.caption.weight(.semibold))
            }
        case .idle where prominent:
            Button {
                startPreparing()
            } label: {
                Label("Prepare Full Document", systemImage: "square.and.arrow.down.on.square")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .accessibilityIdentifier("reader.prepare")
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        case .idle:
            // A real control rather than a bare tinted label. It sat under the
            // toolbar looking like a stray link; it is an action, so it looks
            // like one — and it sits on the right, away from the reading area.
            HStack {
                Spacer()
                Button {
                    startPreparing()
                } label: {
                    Label("Prepare Full Document", systemImage: "square.and.arrow.down.on.square")
                        .font(.caption.weight(.semibold))
                }
                .accessibilityIdentifier("reader.prepare")
                .buttonStyle(.bordered)
                .controlSize(.small)
                .clipShape(Capsule())
            }
        }
    }

    /// The nudge toward Apple's free Enhanced/Premium voice downloads, shown
    /// only while the device has nothing but Compact voices in the user's
    /// language. Inline rather than modal — see `refreshVoiceQualityBanner`.
    private var betterVoicesBanner: some View {
        Button {
            showVoiceGuide = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "waveform.badge.exclamationmark")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mi Speaks can sound better")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("Your device only has Compact voices. Tap for the free upgrade.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button {
                    didDismissVoiceBanner = true
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .padding(6)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Dismiss")
                .accessibilityIdentifier("reader.voiceBanner.dismiss")
            }
            .multilineTextAlignment(.leading)
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color.accentColor.opacity(0.10))
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("reader.voiceBanner")
        .padding(.horizontal, 2)
        .padding(.bottom, 4)
    }

    /// Recompute whether the "better voices" banner should show. Re-run when
    /// the installed voice list changes so the banner disappears the moment a
    /// Premium voice finishes downloading.
    ///
    /// Off the main thread. `speechVoices()` is a synchronous round trip to the
    /// speech service and blocks on a semaphore until it answers; this ran in
    /// the first frame's `onAppear`, so when the service was slow the app never
    /// finished launching. That is what hung the test runner ("hung before
    /// establishing connection") and the UI tests ("Wait for app to idle") on
    /// the simulator, and on a phone it is watchdog-kill territory.
    private func refreshVoiceQualityBanner() {
        #if DEBUG
        if let forced = UITestMode.forcedVoiceBanner {
            needsBetterVoice = forced
            return
        }
        #endif
        let locale = VoiceCatalog.preferredLanguageIdentifier()
        let personalAllowed = VoiceCatalog.personalVoicesAuthorized
        DispatchQueue.global(qos: .utility).async {
            let installed = AVSpeechSynthesisVoice.speechVoices()
            guard !installed.isEmpty else { return }
            let needsBetter = !VoiceCatalog.hasHighQualityVoice(
                in: installed,
                localeIdentifier: locale,
                personalVoicesAllowed: personalAllowed
            )
            DispatchQueue.main.async { needsBetterVoice = needsBetter }
        }
    }

    /// Whether the speech on screen is already a library entry. This — not
    /// the subscription — is the right gate for saving progress, feeding the
    /// widget and restoring on launch, because free users now keep a small
    /// library of their own.
    /// Attach a PDF to the speech already on screen.
    ///
    /// Only accepted when the PDF's own extracted text matches what is saved,
    /// because `PDFStructure`'s page ranges are offsets INTO that text: attach
    /// a document whose text differs and every highlight lands on the wrong
    /// word, silently. A mismatch is offered the one honest remedy instead.
    private func attachPDF(from source: URL) {
        guard let picked = prep.pdfImportWithBytes(file: source) else {
            mismatchedPDF = nil
            return
        }
        guard picked.result.text == spek.speech else {
            mismatchedPDF = (picked.data, picked.result)
            showPDFMismatch = true
            return
        }
        try? PDFStore.save(
            data: picked.data, structure: picked.result.structure, for: spek.speechId
        )
        pdfStructure = picked.result.structure
        showPageView = true
    }

    /// The mismatch remedy: take the PDF's text as well as the PDF, which is
    /// what makes the offsets — and so the highlight — correct again.
    private func adoptMismatchedPDF() {
        guard let (data, imported) = mismatchedPDF else { return }
        mismatchedPDF = nil
        spek.speech = imported.text
        spek.setup()
        // The old position is an offset into text that no longer exists.
        spek.playbackPosition = 0
        cursorPosition = 0
        speechesManager.update(id: spek.speechId, speech: imported.text)
        try? PDFStore.save(data: data, structure: imported.structure, for: spek.speechId)
        pdfStructure = imported.structure
        showPageView = true
    }

    /// The library changed a document's text, PDF or prepared audio. Only
    /// the open one needs anything done.
    private func documentChanged(_ id: UUID) {
        guard id == spek.speechId else { return }
        pdfStructure = PDFStore.structure(for: id)
        if pdfStructure == nil { showPageView = false }
        let text = SpeechText.of(id)
        if text != spek.speech {
            spek.stop()
            spek.speech = text
            spek.setup()
            spek.playbackPosition = 0
            cursorPosition = 0
        }
        if !preparer.isRunning {
            preparer.reset()
            preparer.restore(speechID: id, text: spek.speech, voice: selectedVoiceName)
        }
    }

    private var currentSpeechIsSaved: Bool {
        speechesManager.getSpeech(id: spek.speechId) != nil
    }

    /// Save a freshly imported document into the library when there is room,
    /// pointing `spek.speechId` at it. A full free library still reads the
    /// document — it just doesn't persist — and surfaces the paywall.
    @discardableResult
    private func saveImportedSpeech(_ text: String) -> Bool {
        guard FreeTier.canSaveSpeech(
            currentCount: speechesManager.speeches.count,
            hasPremium: entitlementManager.hasPremium
        ) else {
            presentLibraryFullPaywall()
            return false
        }
        let newSpeech = speechesManager.add(speech: text)
        spek.speechId = newSpeech.id
        return true
    }

    /// The one paywall trigger left on the import path: the free library is
    /// full. Delayed so the document is on screen behind it — the user sees
    /// what they'd be keeping before being asked to pay for it.
    private func presentLibraryFullPaywall() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            self.showPremium = true
        }
    }

    /// Feed the Resume Reading widget: title + progress always, plus the
    /// playback state, current sentence, and current word range that drive
    /// the medium/large families' read-along face while speech is playing.
    /// WidgetBridge dedupes, so timeline reloads land only on word ticks,
    /// sentence boundaries, whole-percent changes, and transport edges.
    private func pushResumeWidgetSnapshot() {
        guard speechesManager.getSpeech(id: spek.speechId) != nil else { return }
        WidgetBridge.updateLastRead(
            speechID: spek.speechId,
            title: SpeechIndexer.title(for: spek.speech),
            progressPercentage: spek.calcPlaybackPercentage(),
            isPlaying: spek.isSpeaking && !spek.isPaused,
            currentSentence: spek.currentSentenceText,
            currentWordRange: spek.currentWordInSentence
        )
    }

    private func restorePlaybackPosition() {
        // Restore the last speech and its position. Library-backed, so it
        // works on the free tier too — the whole point of giving free users
        // a small library is that they can come back to a book tomorrow.
        if let savedUUID = UUID(uuidString: savedSpeechId), let speech = speechesManager.getSpeech(id: savedUUID) {
            // Load the speech content for this ID
            if let speechText = ADadta.shared.string("Mi-Speaks-Speech-" + savedUUID.uuidString) {
                spek.speech = speechText
            }
            // Set the speech ID and position from saved speech
            spek.speechId = savedUUID
            spek.playbackPosition = speech.playbackPosition
        } else if let selectedSpeech = speechesManager.selectedSpeach,
                  selectedSpeech < speechesManager.speeches.count {
            // Use the selected speech if no saved ID
            let speech = speechesManager.speeches[selectedSpeech]
            if let speechText = ADadta.shared.string("Mi-Speaks-Speech-" + speech.id.uuidString) {
                spek.speech = speechText
            }
            spek.speechId = speech.id
            spek.playbackPosition = speech.playbackPosition
            savedSpeechId = speech.id.uuidString
        } else if !speechesManager.speeches.isEmpty {
            // Fallback to first available speech if nothing else works
            let speech = speechesManager.speeches[0]
            if let speechText = ADadta.shared.string("Mi-Speaks-Speech-" + speech.id.uuidString) {
                spek.speech = speechText
            }
            spek.speechId = speech.id
            spek.playbackPosition = speech.playbackPosition
            savedSpeechId = speech.id.uuidString
            speechesManager.selectedSpeach = 0
        } else if savedPlaybackPosition > 0 && spek.playbackPosition == 0 {
            // Nothing in the library to restore — fall back to this scene's
            // own last position (an unsaved paste).
            spek.playbackPosition = savedPlaybackPosition
        }
    }
    
    private func initializeViews() {
        // Initialize position and views
        if spek.playbackPosition > 0 {
            cursorPosition = spek.playbackPosition
            // Ensure the sentence index is set correctly for reader view
            spek.currentSentenceIndex = spek.findSentenceIndex(for: spek.playbackPosition)
            spek.updateVisibleSentences()
            
            // Update the slider position
            if spek.totalCharacters > 0 {
                spek.sliderPosition = Float(spek.playbackPosition) / Float(spek.totalCharacters)
            }
            
            // Force initial scrolling after multiple delays to ensure views are ready
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                self.forceScrolling()
                // Second attempt to ensure it works
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    self.forceScrolling()
                }
            }
        } else {
            // Even if no saved position, ensure proper initialization
            cursorPosition = 0
            spek.currentSentenceIndex = 0
            spek.updateVisibleSentences()
        }
    }
    
    private func forceScrolling() {
        if self.editText {
            // Trigger a cursor position update to force scrolling in editor
            let savedPosition = spek.playbackPosition
            cursorPosition = 0
            DispatchQueue.main.async {
                cursorPosition = savedPosition
            }
        } else {
            // Force update for reader view
            spek.currentSentenceIndex = spek.findSentenceIndex(for: spek.playbackPosition)
            spek.updateVisibleSentences()
        }
    }
}

struct SpeechEditor: UIViewRepresentable {
    @Binding var text: String
    @Binding var cursorPosition: Int
    var initialPosition: Int = 0
    var forceScroll: Bool = false
    
    func makeCoordinator() -> Coordinator {
        Coordinator()
    }
    
    func makeUIView(context: Context) -> UITextView {
        let textView = context.coordinator.textView
        textView.text = text
        // Named so UI tests (and VoiceOver) can find the editor; a bare
        // UIViewRepresentable UITextView is not otherwise addressable.
        textView.accessibilityIdentifier = "SpeechEditor"
        
        // Always use the initial position on first creation
        let targetPosition = initialPosition > 0 ? initialPosition : cursorPosition
        context.coordinator.pendingCursorPosition = targetPosition
        context.coordinator.shouldScrollToPosition = true
        
        return textView
    }
    
    func updateUIView(_ uiView: UITextView, context: Context) {
        // Only update text if it's different
        if uiView.text != text {
            uiView.text = text
        }
        
        // Handle cursor positioning and scrolling
        if let pendingPosition = context.coordinator.pendingCursorPosition,
           context.coordinator.shouldScrollToPosition {
            context.coordinator.pendingCursorPosition = nil
            context.coordinator.shouldScrollToPosition = false
            
            // Set cursor position immediately
            if pendingPosition >= 0 && pendingPosition <= text.count {
                // Make text view first responder to show cursor
                uiView.becomeFirstResponder()
                
                // Set cursor position using UITextRange for better reliability
                if let position = uiView.position(from: uiView.beginningOfDocument, offset: pendingPosition),
                   let textRange = uiView.textRange(from: position, to: position) {
                    uiView.selectedTextRange = textRange
                    
                    // Force immediate scroll
                    let range = NSRange(location: pendingPosition, length: 0)
                    uiView.scrollRangeToVisible(range)
                    
                    // Schedule scrolling after keyboard appears
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        // Force layout to ensure content size is calculated
                        uiView.layoutIfNeeded()
                        
                        // Scroll to make cursor visible at top of viewport above keyboard
                        if let position = uiView.position(from: uiView.beginningOfDocument, offset: pendingPosition) {
                            let caretRect = uiView.caretRect(for: position)
                            
                            // Get keyboard height (estimate if not available)
                            _ = context.coordinator.keyboardHeight > 0 ? context.coordinator.keyboardHeight : 350
                            
                            // Position cursor at top of visible area (above keyboard)
                            // Add small offset (50 points) so cursor isn't right at the edge
                            let targetY = max(0, caretRect.origin.y - 50)
                            
                            uiView.setContentOffset(CGPoint(x: 0, y: targetY), animated: true)
                            
                            // Re-set cursor to ensure it's visible and blinking
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                uiView.selectedTextRange = textRange
                                uiView.becomeFirstResponder()
                            }
                        }
                    }
                } else {
                    // Fallback to NSRange if UITextRange fails
                    let range = NSRange(location: pendingPosition, length: 0)
                    uiView.selectedRange = range
                    uiView.scrollRangeToVisible(range)
                }
            }
        }
        // Don't force cursor repositioning during normal editing
        // The cursor position is managed by the text view delegate
        
        // Update callbacks
        context.coordinator.textChanged = { string in
            text = string
        }
        context.coordinator.cursorPositionChanged = { int in
            // Defer state update to avoid modifying state during view update
            DispatchQueue.main.async {
                cursorPosition = int
            }
        }
    }
    
    class Coordinator: NSObject, UITextViewDelegate {
        var cursorPositionChanged: ((Int)->Void)?
        var textChanged: ((String) -> ())?
        var pendingCursorPosition: Int?
        var shouldScrollToPosition: Bool = false
        var lastKnownPosition: Int = 0
        var keyboardHeight: CGFloat = 0
        
        override init() {
            super.init()
            setupKeyboardObservers()
        }
        
        deinit {
            NotificationCenter.default.removeObserver(self)
        }
        
        func setupKeyboardObservers() {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(keyboardWillShow),
                name: UIResponder.keyboardWillShowNotification,
                object: nil
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(keyboardWillHide),
                name: UIResponder.keyboardWillHideNotification,
                object: nil
            )
        }
        
        @objc func keyboardWillShow(_ notification: Notification) {
            if let keyboardFrame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect {
                keyboardHeight = keyboardFrame.height
            }
        }
        
        @objc func keyboardWillHide(_ notification: Notification) {
            keyboardHeight = 0
        }
        
        lazy var textView: UITextView = {
            let textView = UITextView()
            textView.font = .preferredFont(from: .title)
            textView.delegate = self
            textView.isScrollEnabled = true
            textView.alwaysBounceVertical = true
            textView.showsVerticalScrollIndicator = true
            return textView
        }()
        
        func textViewDidChange(_ textView: UITextView) {
            textChanged?(textView.text)
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            var cursorPosition = 0
            if let selectedRange = textView.selectedTextRange {
                cursorPosition = textView.offset(from: textView.beginningOfDocument, to: selectedRange.start)
            }
            cursorPositionChanged?(cursorPosition)
        }
    }
}

extension UIFont {
    class func preferredFont(from font: Font) -> UIFont {
        let uiFont: UIFont
        
        switch font {
        case .largeTitle:
            uiFont = UIFont.preferredFont(forTextStyle: .largeTitle)
        case .title:
            uiFont = UIFont.preferredFont(forTextStyle: .title1)
        case .title2:
            uiFont = UIFont.preferredFont(forTextStyle: .title2)
        case .title3:
            uiFont = UIFont.preferredFont(forTextStyle: .title3)
        case .headline:
            uiFont = UIFont.preferredFont(forTextStyle: .headline)
        case .subheadline:
            uiFont = UIFont.preferredFont(forTextStyle: .subheadline)
        case .callout:
            uiFont = UIFont.preferredFont(forTextStyle: .callout)
        case .caption:
            uiFont = UIFont.preferredFont(forTextStyle: .caption1)
        case .caption2:
            uiFont = UIFont.preferredFont(forTextStyle: .caption2)
        case .footnote:
            uiFont = UIFont.preferredFont(forTextStyle: .footnote)
        case .body:
            fallthrough
        default:
            uiFont = UIFont.preferredFont(forTextStyle: .body)
        }
        
        return uiFont
    }
}

struct SentenceView: View {
    let sentence: SentenceSegment
    let isCenter: Bool
    let sentenceIndex: Int
    let totalSentences: Int
    let onTap: () -> Void
    
    var body: some View {
        ZStack {
            if sentence.currentWordRange != nil && isCenter {
                // Highlighted word version
                highlightedText()
            } else {
                // Regular text
                Text(sentence.text)
                    .font(.title2) // Consistent font size
                    .foregroundColor(isCenter ? .primary : .secondary.opacity(0.5))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true) // Allow text wrapping
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .opacity(fadeOpacity())
        .animation(.easeInOut(duration: 0.1), value: isCenter) // Faster animation
        .animation(.easeInOut(duration: 0.05), value: sentence.currentWordRange) // Very fast word updates
        .onTapGesture {
            onTap()
        }
    }
    
    private func highlightedText() -> some View {
        // Create attributed string with highlighted word
        let fullText = sentence.text
        let wordRange = sentence.currentWordRange ?? NSRange(location: 0, length: 0)
        
        var attributedString = AttributedString(fullText)
        
        // Apply highlight to current word if in valid range
        if wordRange.location >= 0 && wordRange.location + wordRange.length <= fullText.count {
            let startIndex = attributedString.index(attributedString.startIndex, offsetByCharacters: wordRange.location)
            let endIndex = attributedString.index(startIndex, offsetByCharacters: wordRange.length)
            attributedString[startIndex..<endIndex].backgroundColor = .accent.opacity(0.3)
            //Color(.sRGB, red: 255.0, green: 73.0, blue: 240.0)
            attributedString[startIndex..<endIndex].foregroundColor = .primary
        }
        
            return Text(attributedString)
                .font(.title2)
                .foregroundColor(.primary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
    }
    
    private func findCurrentWordIndex(words: [String.SubSequence], wordRange: NSRange) -> Int {
        var currentLocation = 0
        
        for (index, word) in words.enumerated() {
            let wordLength = word.count
            if wordRange.location >= currentLocation && wordRange.location < currentLocation + wordLength {
                return index
            }
            currentLocation += wordLength + 1 // +1 for space
        }
        
        return -1
    }
    
    private func fadeOpacity() -> Double {
        if isCenter {
            return 1.0
        }
        
        // Calculate fade based on distance from center
        let centerIndex = totalSentences / 2
        let distance = abs(sentenceIndex - centerIndex)
        let maxDistance = Double(totalSentences / 2)
        
        // Gradual fade from 0.8 to 0.3 based on distance
        let minOpacity = 0.3
        let maxOpacity = 0.8
        let opacity = maxOpacity - (Double(distance) / maxDistance) * (maxOpacity - minOpacity)
        
        return max(minOpacity, opacity)
    }
}

struct VoicePickerView: View {
    @ObservedObject var spek: SpeakEasy
    @Binding var selectedVoice: String
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var entitlementManager: EntitlementManager
    @StateObject private var previewer = VoicePreviewer()
    @StateObject private var installer = StudioVoiceInstaller()
    @StateObject private var studioPreviewer = StudioVoicePreviewer()
    @AppStorage(SpeakEasy.showAllLanguagesDefaultsKey) private var showAllLanguages = false

    var body: some View {
        NavigationView {
            List {
                if StudioEngine.isAvailable {
                    studioSection
                }
                ElevenLabsVoiceSections(selectedVoice: $selectedVoice) { dismiss() }
                Section {
                    Toggle("Show All Languages", isOn: $showAllLanguages)
                        .accessibilityIdentifier("voicePicker.showAllLanguages")
                } footer: {
                    if !showAllLanguages {
                        Text("Showing voices for your language. Personal voices appear once authorized on this device.")
                    }
                }
                Section {
                    if spek.pickerVoices.isEmpty {
                        Text("Loading voices...")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(spek.pickerVoices, id: \.identifier) { voice in
                            HStack {
                                Button(action: {
                                    selectedVoice = voice.name
                                    dismiss()
                                }) {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(voice.name)
                                                    .foregroundColor(.primary)
                                                VoiceQualityBadge(voice: voice)
                                            }
                                            if showAllLanguages {
                                                Text(voice.language)
                                                    .font(.caption)
                                                    .foregroundColor(.secondary)
                                            }
                                        }
                                        Spacer()
                                        if selectedVoice == voice.name {
                                            Image(systemName: "checkmark")
                                                .foregroundColor(.accentColor)
                                        }
                                    }
                                }
                                .accessibilityIdentifier("voicePicker.voice.\(voice.identifier)")
                                .uiTestValue(selectedVoice == voice.name ? "selected" : "")
                                Button(action: {
                                    previewer.preview(voice: voice)
                                }) {
                                    Image(systemName: "speaker.wave.2.circle.fill")
                                        .font(.title2)
                                        .foregroundColor(.accentColor)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Preview \(voice.name)")
                                .accessibilityIdentifier("voicePicker.preview.\(voice.identifier)")
                            }
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                // Hidden once Studio Voices are available: this button offers
                // Apple's downloadable voices, which are a step DOWN from a
                // Studio voice, so showing it there points the user at the
                // worse option.
                if !(StudioVoiceStore.isModelInstalled && entitlementManager.hasPremium) {
                // Pushed, not presented: handing a second sheet back to
                // ContentView across this sheet's dismissal is the pattern
                // that leaves SwiftUI on a blank window-locking sheet.
                NavigationLink {
                    VoiceQualityGuideContent()
                        .navigationTitle("Better Voices")
                        .navigationBarTitleDisplayMode(.inline)
                } label: {
                    Label("Get Better Voices", systemImage: "arrow.down.circle")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 12)
                                .fill(Color.accentColor.opacity(0.15))
                        )
                }
                .padding(.horizontal)
                .padding(.bottom, 8)
                .accessibilityIdentifier("voicePicker.betterVoices")
                }
            }
            .navigationTitle("Select Voice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .accessibilityIdentifier("voicePicker.done")
                }
            }
            .onChange(of: showAllLanguages) { _, _ in
                spek.refilterVoices()
            }
            .onAppear {
                // The launch-time listing runs at background QoS; on a busy
                // device the picker could sit on "Loading voices..." for many
                // seconds behind it. Opening the picker is the user waiting.
                if spek.pickerVoices.isEmpty {
                    spek.refilterVoices()
                }
            }
            .onDisappear {
                previewer.stop()
                studioPreviewer.stop()
            }
        }
    }

    /// Studio Voices — neural, on device, Premium. Above the system voices
    /// because they are the reason to open this screen.
    @ViewBuilder
    private var studioSection: some View {
        Section {
            if !entitlementManager.hasPremium {
                Text("Studio Voices are part of Premium.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if !StudioVoiceStore.isModelInstalled {
                VStack(alignment: .leading, spacing: 8) {
                    Text("A one-time download of \(StudioVoiceInstaller.approximateDownloadDescription) is needed. Wi-Fi recommended.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    switch installer.phase {
                    case let .downloading(completed, total):
                        ProgressView(value: installer.phase.fraction)
                        Text(total > 0
                             ? "\(StudioVoiceInstaller.formatted(bytes: completed)) of \(StudioVoiceInstaller.formatted(bytes: total))"
                             : "starting…")
                            .font(.caption.monospaced())
                        Button("Cancel") { installer.cancel() }.font(.caption)
                    case .verifying:
                        ProgressView()
                    case let .failed(message):
                        Text(message).font(.caption).foregroundStyle(.orange)
                        Button("Try again") { installer.install() }
                    default:
                        Button("Download Studio Voices") { installer.install() }
                            .buttonStyle(.borderedProminent)
                    }
                }
            } else {
                // How many of the 28 are actually here. Without this the only
                // way to discover a partial download was to tap voices one at a
                // time and find them silent.
                if !installer.missingVoices.isEmpty {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(installer.installedVoices.count) of \(StudioVoice.all.count) voices downloaded")
                                .font(.footnote.weight(.medium))
                            Text("Each one is about 510 KB.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if installer.downloadingVoice != nil {
                            ProgressView().controlSize(.small)
                        } else {
                            Button("Get the rest") { installer.installMissingVoices() }
                                .font(.caption.weight(.semibold))
                        }
                    }
                }
                ForEach(StudioVoice.all) { studio in
                    HStack {
                        Button {
                            // A voice that is not here yet is a download, not a
                            // dead row — and it should end up SELECTED, which is
                            // what the tap asked for. Choosing a voice whose
                            // pack is missing used to leave the reader silently
                            // falling back to a system voice: a different voice
                            // entirely, with nothing said about it.
                            guard installer.installedVoices.contains(studio.id) else {
                                Task {
                                    await installer.fetchAndRefresh(studio.id)
                                    if installer.installedVoices.contains(studio.id) {
                                        selectedVoice = studio.id
                                        dismiss()
                                    }
                                }
                                return
                            }
                            selectedVoice = studio.id
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(studio.displayName).foregroundStyle(.primary)
                                        Text("Studio")
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 6).padding(.vertical, 2)
                                            .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                                            .foregroundStyle(Color.accentColor)
                                    }
                                    Text(studio.accent.label)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if selectedVoice == studio.id {
                                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                } else if installer.downloadingVoice == studio.id {
                                    ProgressView().controlSize(.mini)
                                } else if !installer.installedVoices.contains(studio.id) {
                                    // Not a spinner. A spinner here promised
                                    // progress that nothing was making — after a
                                    // partial install it span for ever on every
                                    // voice the device happened not to have.
                                    Image(systemName: "arrow.down.circle")
                                        .foregroundStyle(Color.accentColor)
                                        .accessibilityLabel("Download \(studio.displayName)")
                                }
                            }
                        }
                        .accessibilityIdentifier("voicePicker.studio.\(studio.id)")
                        .uiTestValue(selectedVoice == studio.id ? "selected" : "")
                        // Same spoken preview the system voices get — and it
                        // fetches the pack first when there isn't one. Disabling
                        // it meant a tap did nothing at all, which is how a
                        // missing 510 KB download presented itself: as a voice
                        // that simply had no sound.
                        Button {
                            guard installer.installedVoices.contains(studio.id) else {
                                Task {
                                    await installer.fetchAndRefresh(studio.id)
                                    if installer.installedVoices.contains(studio.id) {
                                        studioPreviewer.preview(studio)
                                    }
                                }
                                return
                            }
                            studioPreviewer.preview(studio)
                        } label: {
                            if studioPreviewer.busyVoice == studio.id
                                || installer.downloadingVoice == studio.id {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "speaker.wave.2.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Preview \(studio.displayName)")
                    }
                }
            }
        } header: {
            Text("Studio Voices")
        } footer: {
            if entitlementManager.hasPremium, StudioVoiceStore.isModelInstalled {
                Text("Neural voices rendered on this device. Tap \(Image(systemName: "arrow.down.circle")) to add a voice you don't have yet — each one is about 510 KB. Audio is prepared ahead while Mi Speaks is open, so it keeps playing when the screen locks.")
            }
        }
    }
}


/// "Premium" / "Enhanced" / "Compact" next to a voice name. Apple installs
/// only Compact voices with the OS, so without this the picker presents the
/// worst voice on the device as though it were equal to the best one.
struct VoiceQualityBadge: View {
    let voice: AVSpeechSynthesisVoice

    private var isHighQuality: Bool {
        VoiceCatalog.qualityRank(voice.voiceQuality) > 0
    }

    var body: some View {
        Text(VoiceCatalog.qualityLabel(for: voice.voiceQuality))
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule().fill(
                    isHighQuality
                        ? Color.accentColor.opacity(0.18)
                        : Color.secondary.opacity(0.14)
                )
            )
            .foregroundStyle(isHighQuality ? Color.accentColor : Color.secondary)
            .accessibilityLabel(
                Text("\(VoiceCatalog.qualityLabel(for: voice.voiceQuality)) quality")
            )
    }
}

/// How to install Apple's Enhanced and Premium voices.
///
/// These are free downloads that transform how the app sounds, and almost
/// nobody knows they exist. The steps are spelled out because there is no
/// public API that deep-links into the Voices pane; the `App-Prefs:` link
/// below is the same one Help already ships and, on current iOS, usually
/// lands on Settings' root rather than Accessibility — hence the written
/// steps rather than relying on it.
struct VoiceQualityGuideView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            VoiceQualityGuideContent()
                .navigationTitle("Better Voices")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Done") { dismiss() }
                            .accessibilityIdentifier("voiceGuide.done")
                    }
                }
        }
    }
}

/// The guide's body, usable either pushed (from the voice picker) or
/// presented as a sheet (from the banner).
struct VoiceQualityGuideContent: View {

    private struct Step: Identifiable {
        let id = UUID()
        let icon: String
        let text: LocalizedStringKey
    }

    private let steps: [Step] = [
        Step(icon: "gear", text: "Open the **Settings** app"),
        Step(icon: "accessibility", text: "Tap **Accessibility**"),
        Step(icon: "speaker.wave.2", text: "Tap **Spoken Content**, then **Voices**"),
        Step(icon: "character.bubble", text: "Pick your language"),
        Step(icon: "arrow.down.circle", text: "Download a voice marked **Premium** — or **Enhanced** if there isn't one"),
        Step(icon: "checkmark.circle", text: "Come back to Mi Speaks and pick it in the voice list"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Mi Speaks can sound a lot better")
                    .font(.title2.weight(.bold))

                Text("Your iPhone ships with **Compact** voices — the smallest and most robotic ones Apple makes. **Enhanced** and **Premium** voices are free downloads that sound dramatically more natural, and Mi Speaks will use them automatically once they're installed.")
                    .foregroundStyle(.secondary)

                ForEach(steps.indices, id: \.self) { index in
                    let step = steps[index]
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Image(systemName: step.icon)
                            .font(.title3)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Step \(index + 1)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(step.text)
                        }
                    }
                }

                if let url = URL(string: "App-Prefs:root=ACCESSIBILITY") {
                    Link(destination: url) {
                        Label("Open Settings", systemImage: "gear")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 4)
                }

                Text("Premium voices are 100–300 MB each, so download them on Wi-Fi. Nothing you read leaves your device with these voices — they speak offline.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}


extension ContentView {
    private var stackedLayout: some View {
        VStack(spacing: isCompactHeight ? 4 : nil) {
            logoHeader
            topControlRow
            readerContent
            voiceStatusStrip
            transportRow
        }
    }

    /// Wide canvases: supporting info and every control stacked on the LEFT,
    /// the reader / page view / editor (with its slider) filling the RIGHT.
    private var wideLayout: some View {
        HStack(alignment: .top, spacing: 16) {
            GeometryReader { geo in
                ScrollView {
                    VStack(spacing: 8) {
                        wideLogoHeader
                        betterVoicesBannerIfNeeded
                        wideControls(tile: min(max(geo.size.height * 0.082, 46), 72))
                    }
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .frame(width: 360)
            .frame(maxHeight: .infinity, alignment: .top)
            .accessibilityElement(children: .contain)
            VStack(spacing: 0) {
                readerBody
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 12)
    }

    @ViewBuilder private var betterVoicesBannerIfNeeded: some View {
        if needsBetterVoice && !didDismissVoiceBanner && !StudioVoiceStore.isModelInstalled
            && !CloudVoiceID.isCloud(selectedVoiceName) {
            betterVoicesBanner
        }
    }

    @ViewBuilder private var readerContent: some View {
        betterVoicesBannerIfNeeded
        readerBody
    }

    /// The way to the plans, up with the title: away from the text and the playback controls, so it is never in the
    /// way of someone speaking with the app. A small quiet icon once Premium is on, and it never moves or pulses.
    private var plansButton: some View {
        SuitePlansButton(owned: entitlementManager.hasPremium,
                         colors: [Color(red: 0.784, green: 0.082, blue: 0.565), Color(red: 0.769, green: 0.086, blue: 0.247)],
                         compact: true) { showPremium = true }
            .transaction { $0.animation = nil; $0.disablesAnimations = true }
    }

    @ViewBuilder private var logoHeader: some View {
            // The logo header is portrait-only; in landscape a small mark sits
            // in the control row instead.
            if !isCompactHeight {
                HStack {
                    Image(
                        uiImage: #imageLiteral(resourceName: "Logo.png")).resizable().scaledToFit()
                        .frame(maxWidth: 75)
                    Text("Mi Speaks")
                        .font(.largeTitle)
                        .accessibilityIdentifier("reader.title")
                }
                .font(.title)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .trailing) { plansButton.padding(.trailing, 16) }
            }
    }

    @ViewBuilder private var topControlRow: some View {
            HStack {
                if isCompactHeight {
                    Image(uiImage: #imageLiteral(resourceName: "Logo.png"))
                        .resizable().scaledToFit()
                        .frame(width: 28, height: 28)
                        .accessibilityLabel("Mi Speaks")
                        .accessibilityIdentifier("reader.compactLogo")
                }
                Spacer()
                Button {
                    // The library is open to everyone — free keeps up to
                    // FreeTier.savedSpeechLimit speeches. Only flush the
                    // in-progress text when it is ALREADY a library entry;
                    // update(id:speech:) adds when the id is unknown, which
                    // would let a free user past the limit through the back door.
                    if !spek.speech.isEmpty && currentSpeechIsSaved {
                        speechesManager.update(id: spek.speechId, speech: spek.speech)
                    }
                    self.speechesView.toggle()
                } label: {
                    Image(systemName: "list.bullet.rectangle.portrait")
                }.padding(topRowPadding).glassEffect(.regular, in: .circle)
                .accessibilityLabel("Library")
                .accessibilityIdentifier("reader.library")
                Spacer()
                Button {
                    self.openFile.toggle()
                } label: {
                    Image(systemName: "doc.richtext")
                }.padding(topRowPadding).glassEffect(.regular, in: .circle)
                .accessibilityLabel("Import PDF")
                .accessibilityIdentifier("reader.importPDF")
                Spacer()
                PhotosPicker(
                    selection: $selectedItems,
                    matching: .images,
                    photoLibrary: .shared()
                ) {
                    Image(systemName: "text.viewfinder")
                }.padding(topRowPadding).glassEffect(.regular, in: .circle)
                .accessibilityLabel("Scan Text from Images")
                .accessibilityIdentifier("reader.scanText")
                Spacer()
                if !spek.speech.isEmpty {
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            self.editText.toggle()
                        }
                        if self.editText {
                            // Switching to editor - jump to playback position
                            cursorPosition = spek.playbackPosition
                            focused = true
                            // Mark that we're editing to prevent forced reader mode
                            speechSelected = false
                            didStartEditing = true
                        } else {
                            // Switching to reader - sync edits and jump to position
                            spek.setup() // Re-parse sentences with edited text
                            spek.playbackPosition = cursorPosition // Update playback to cursor
                            spek.currentSentenceIndex = spek.findSentenceIndex(for: cursorPosition)
                            spek.updateVisibleSentences()
                            didStartEditing = false
                        }
                    }) {
                        Image(systemName: editText ? "text.alignleft" : "square.and.pencil")
                    }.padding(topRowPadding).glassEffect(.regular, in: .circle)
                    .accessibilityLabel("Edit Mode")
                    .accessibilityAddTraits(editText ? .isSelected : [])
                    .accessibilityIdentifier("reader.editToggle")
                    .uiTestValue(editText ? "editing" : "reading")
                    Spacer()
                }
                Button {
                    // Clear speech and switch to edit mode
                    spek.speech = ""
                    spek.playbackPosition = 0
                    cursorPosition = 0
                    editText = true
                    focused = true
                    didStartEditing = true
                    speechSelected = false
                } label: {
                    Image(systemName: "trash")
                }.padding(topRowPadding).glassEffect(.regular, in: .circle)
                .accessibilityLabel("Clear Text")
                .accessibilityIdentifier("reader.clear")
                Spacer()
                // In landscape there is no title row, so the plans button sits at the end of this one.
                if isCompactHeight {
                    plansButton
                    Spacer()
                }
            }
            .font(isCompactHeight ? .title3 : .title)
    }

    @ViewBuilder private var readerBody: some View {
            if showPageView, let pdfStructure, !spek.speech.isEmpty {
                PDFPageReaderView(
                    documentURL: PDFStore.documentURL(for: spek.speechId),
                    structure: pdfStructure,
                    wordLocation: spek.playbackPosition,
                    wordLength: spek.currentWordInSentence?.length ?? 0,
                    jumpToken: pdfJumpToken,
                    jumpTarget: pdfJumpTarget,
                    onTapWord: { character in
                        // Snap to the word under the finger: PDFKit reports the
                        // exact character, which is mid-word for most taps.
                        let snapped = PDFTapMapping.startOfWord(
                            containing: character, in: spek.speech as NSString
                        )
                        spek.setPlaybackPosition(character: snapped, voice: selectedVoiceName)
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("reader.pageView")
            } else if !self.editText && !spek.speech.isEmpty {
                VStack(spacing: 10) {
                    GeometryReader { geometry in
                        ScrollViewReader { proxy in
                            ScrollView {
                                VStack(spacing: 12) { // Better performance than LazyVStack for small lists
                                    ForEach(Array(spek.visibleSentences.enumerated()), id: \.element.id) { index, sentence in
                                    SentenceView(
                                        sentence: sentence,
                                        isCenter: sentence.isActive,
                                        sentenceIndex: index,
                                        totalSentences: spek.visibleSentences.count,
                                        onTap: {
                                            if !spek.isSpeaking && !spek.isPaused {
                                                // Set cursor to current playback position when switching to editor
                                                cursorPosition = spek.playbackPosition
                                                self.editText = true
                                            }
                                        }
                                    )
                                    .id(sentence.id)
                                    .accessibilityIdentifier("reader.sentence.\(index)")
                                }
                            }
                            .padding()
                            // scrollDisabled, not disabled: the reader drives the
                            // scrolling, but `.disabled(true)` also swallowed the
                            // sentences' tap-to-edit (and VoiceOver read every
                            // sentence as dimmed).
                            }.scrollDisabled(true).scrollClipDisabled(!isCompactHeight)
                                .ignoresSafeArea(edges: [.top, .bottom])
                        .onChange(of: spek.currentSentenceIndex) { _, newIndex in
                            // Debounce the scroll to prevent multiple updates per frame
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                                if spek.currentSentenceIndex == newIndex,
                                   let activeSentence = spek.visibleSentences.first(where: { $0.isActive }) {
                                    withAnimation(.easeInOut(duration: 0.3)) {
                                        proxy.scrollTo(activeSentence.id, anchor: .center)
                                    }
                                }
                            }
                        }
                        .onAppear {
                            // Adjust visible sentence count based on screen height
                            let screenHeight = geometry.size.height
                            if screenHeight < 500 { // Very small phones
                                spek.visibleSentenceCount = 10
                            } else if screenHeight < 600 { // Small phones
                                spek.visibleSentenceCount = 15
                            } else if screenHeight < 700 { // Standard phones
                                spek.visibleSentenceCount = 25
                            } else if screenHeight < 850 { // Large phones (Pro Max)
                                spek.visibleSentenceCount = 30
                            } else { // iPads
                                spek.visibleSentenceCount = 40
                            }
                            
                            // Always ensure current sentence index is set based on playback position
                            if spek.playbackPosition > 0 {
                                let correctIndex = spek.findSentenceIndex(for: spek.playbackPosition)
                                if spek.currentSentenceIndex != correctIndex {
                                    spek.currentSentenceIndex = correctIndex
                                }
                            }
                            
                            // Update visible sentences and ensure current position is shown
                            spek.updateVisibleSentences()
                            
                            // Scroll to active sentence with multiple attempts to ensure it works
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                                if let activeSentence = spek.visibleSentences.first(where: { $0.isActive }) {
                                    proxy.scrollTo(activeSentence.id, anchor: .top)
                                    
                                    // Second attempt to ensure scrolling happens
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                        withAnimation(.easeInOut(duration: 0.2)) {
                                            proxy.scrollTo(activeSentence.id, anchor: .top)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                    
                    // Media player controls
                    VStack(spacing: 8) {
                        Slider(value: Binding(
                            get: { spek.sliderPosition },
                            set: { newValue in
                                spek.sliderPosition = newValue
                                // Seek on the value itself. An adjustment that is
                                // not a drag — VoiceOver's swipe up/down, which
                                // never reports editing — moved the slider and its
                                // percentage while the reading position stayed put.
                                if !spek.isSpeaking && !spek.isPaused {
                                    spek.setPlaybackPosition(percentage: newValue)
                                }
                            }
                        ), in: 0...1) { editing in
                            if !editing && !spek.isSpeaking {
                                spek.setPlaybackPosition(percentage: spek.sliderPosition)
                            }
                        }
                        .disabled(spek.isSpeaking || spek.isPaused)
                        .accessibilityIdentifier("reader.slider")
                        
                        HStack {
                            Text("Sentence \(spek.currentSentenceIndex + 1)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .accessibilityIdentifier("reader.sentenceLabel")
                            Spacer()
                            Text("\(Int(spek.sliderPosition * 100))%")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .accessibilityIdentifier("reader.percent")
                        }
                    }
                    .padding(.horizontal)
                }
            } else {
                SpeechEditor(text: $spek.speech, cursorPosition: $cursorPosition, initialPosition: spek.playbackPosition, forceScroll: editText)
                .id("editor-\(editText)-\(spek.speechId)") // Force view recreation when switching
                .focused($focused)
                .font(.title)
                .frame(maxHeight: .infinity)
                .onChange(of: cursorPosition) { _, position in
                    // Only update playback position if not currently playing
                    // This prevents feedback loops during editing
                    if !spek.isSpeaking && !spek.isPaused {
                        spek.playbackPosition = position
                    }
                }
                .onAppear {
                    // Set cursor to current playback position when editor appears
                    cursorPosition = spek.playbackPosition
                    focused = true
                }
            }
    }

    @ViewBuilder private var transportRow: some View {
            HStack {
                Button(action: {
                    if spek.isSpeaking && !spek.isPaused {
                        spek.stop()
                    } else if spek.isPaused {
                        spek.resume()
                    } else {
                        // Ensure any edits are saved before playing
                        if self.editText {
                            spek.setup() // Re-parse with edited text
                        }
                        self.editText = false
                        spek.speak(selectedVoiceName)
                    }
                }, label: {
                    Image(systemName: spek.isSpeaking ? "pause" : "play")
                }).padding(8).glassEffect(.regular, in: .circle)
                .accessibilityIdentifier("reader.playPause")
                .uiTestValue(spek.isPaused ? "paused" : (spek.isSpeaking ? "playing" : "stopped"))
                
                if !spek.isSpeaking && !spek.isPaused {
                    Spacer()
                    Menu {
                        ForEach(spek.availablePlaybackSpeeds, id: \.self) { speed in
                            Button(action: {
                                if !entitlementManager.hasPremium {
                                    showPremium = true
                                    return
                                }
                                spek.playbackSpeed = speed
                                spek.turbo = false
                            }) {
                                HStack {
                                    // %g, not %.2g: two significant digits
                                    // labelled 1.25 "1.2x" and 1.75 "1.8x".
                                    Text("\(speed, specifier: "%g")x")
                                    if spek.playbackSpeed == speed && !spek.turbo {
                                        Image(systemName: "checkmark")
                                    }
                                    if !entitlementManager.hasPremium && speed != 1.0 {
                                        Image(systemName: "crown.fill")
                                            .foregroundColor(.orange)
                                            .font(.caption)
                                    }
                                }
                            }
                        }
                        Divider()
                        Button(action: {
                            if !entitlementManager.hasPremium {
                                showPremium = true
                                return
                            }
                            spek.turbo.toggle()
                            if spek.turbo {
                                spek.playbackSpeed = 1.0
                            }
                        }) {
                            HStack {
                                Text("Turbo (1.25x)")
                                if spek.turbo {
                                    Image(systemName: "checkmark")
                                }
                                if !entitlementManager.hasPremium {
                                    Image(systemName: "crown.fill")
                                        .foregroundColor(.orange)
                                        .font(.caption)
                                }
                            }
                        }
                    } label: {
                        if spek.turbo {
                            Image(systemName: "bolt.fill")
                        } else if spek.playbackSpeed != 1.0 {
                            Text("\(spek.playbackSpeed, specifier: "%g")x")
                                .font(.body)
                        } else {
                            Image(systemName: "gauge")
                        }
                    }.padding(8).glassEffect(.regular, in: .circle)
                    .accessibilityLabel("Playback Speed")
                    .accessibilityIdentifier("reader.speedMenu")
                    .uiTestValue(spek.turbo ? "turbo" : String(format: "%gx", spek.playbackSpeed))
                    Spacer()
                    if spek.isExporting {
                        VStack(spacing: 2) {
                            ProgressView(value: spek.exportProgress)
                                .frame(width: 30)
                            Text("\(Int(spek.exportProgress * 100))%")
                                .font(.caption2)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            showCancelExportAlert = true
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityIdentifier("reader.exportProgress")
                    } else {
                        Button(action: {
                            if !entitlementManager.hasPremium {
                                showPremium = true
                                return
                            }
                            spek.share(
                                selectedVoiceName,
                                fileURL: FileManager().temporaryDirectory.appendingPathComponent("Mi-Speaks-" + Date().ISO8601Format().replacingOccurrences(of: ":", with: "-") + ".m4a")
                            )
                        }, label: {
                            Image(systemName: "square.and.arrow.up")
                        }).padding(8).glassEffect(.regular, in: .circle)
                        .accessibilityLabel("Export to audio")
                        .accessibilityIdentifier("reader.export")
                    }
                    Spacer()
                    Button(action: {
                        showVoicePicker = true
                    }) {
                        Image(systemName: "voiceover")
                    }.padding(8).glassEffect(.regular, in: .circle)
                    .accessibilityLabel("Select Voice")
                    .accessibilityIdentifier("reader.voicePicker")
                }
                Spacer()
                if pdfStructure == nil, currentSpeechIsSaved, !spek.speech.isEmpty {
                    // The same slot the page-view button occupies, so the way
                    // to GET page view is where page view would have been.
                    Button {
                        attachPDF = true
                    } label: {
                        Image(systemName: "doc.badge.plus")
                    }
                    .padding(8).glassEffect(.regular, in: .circle)
                    .accessibilityLabel("Attach the original PDF")
                    .accessibilityIdentifier("reader.attachPDF")
                    Spacer()
                }
                if pdfStructure != nil {
                    Button {
                        showPageView.toggle()
                    } label: {
                        Image(systemName: showPageView ? "text.alignleft" : "doc.richtext.fill")
                    }.padding(8).glassEffect(.regular, in: .circle)
                    .accessibilityIdentifier("reader.pageViewToggle")
                    .uiTestValue(showPageView ? "pages" : "text")
                    Spacer()
                    if pdfStructure?.chapters.isEmpty == false {
                        Button {
                            showChapters = true
                        } label: {
                            Image(systemName: "list.bullet.indent")
                        }.padding(8).glassEffect(.regular, in: .circle)
                        .accessibilityIdentifier("reader.chapters")
                        Spacer()
                    }
                }
                Button {
                    self.showHelp.toggle()
                } label: {
                    Image(systemName: "questionmark.circle")
                }.padding(8).glassEffect(.regular, in: .circle)
                .accessibilityLabel("Help")
                .accessibilityIdentifier("reader.help")
            }
            .font(.title3)
            // Seven controls at .title with 10pt padding came to roughly 340pt
            // of glyph and padding on a 440pt screen, leaving the spacers
            // nothing — it read as crammed on the largest iPhone, never mind a
            // smaller one. .title3 with 8pt padding gives the row back about
            // 90pt of breathing space without shrinking the tap targets below
            // the 44pt minimum.
    }
}

// MARK: - Wide layout: labeled control panel

/// A large labeled tile for the wide layout's left column.
private struct WideTileLabel: View {
    nonisolated let title: String
    nonisolated let symbol: String
    nonisolated let subtitle: String?
    nonisolated let height: CGFloat
    nonisolated let horizontal: Bool

    nonisolated init(title: String, symbol: String, subtitle: String? = nil,
                     height: CGFloat, horizontal: Bool = false) {
        self.title = title
        self.symbol = symbol
        self.subtitle = subtitle
        self.height = height
        self.horizontal = horizontal
    }

    var body: some View {
        Group {
            if horizontal {
                HStack(spacing: 8) {
                    Image(systemName: symbol).font(.title3)
                    VStack(alignment: .leading, spacing: 0) {
                        label.font(.subheadline.weight(.semibold))
                        if let subtitle, !subtitle.isEmpty {
                            Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            } else {
                VStack(spacing: 2) {
                    Image(systemName: symbol).font(.body)
                    label.font(.caption2.weight(.semibold))
                }
            }
        }
        .padding(.horizontal, horizontal ? 6 : 2)
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
        .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 16))
        .contentShape(RoundedRectangle(cornerRadius: 16))
    }

    private var label: some View {
        Text(LocalizedStringKey(title))
            .multilineTextAlignment(horizontal ? .leading : .center)
            .lineLimit(2)
            .minimumScaleFactor(0.75)
    }
}

extension ContentView {
    private func wideHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var speedMenuItems: some View {
        ForEach(spek.availablePlaybackSpeeds, id: \.self) { speed in
            Button(action: {
                if !entitlementManager.hasPremium { showPremium = true; return }
                spek.playbackSpeed = speed
                spek.turbo = false
            }) {
                HStack {
                    Text("\(speed, specifier: "%g")x")
                    if spek.playbackSpeed == speed && !spek.turbo { Image(systemName: "checkmark") }
                    if !entitlementManager.hasPremium && speed != 1.0 {
                        Image(systemName: "crown.fill").foregroundColor(.purple).font(.caption)
                    }
                }
            }
        }
        Divider()
        Button(action: {
            if !entitlementManager.hasPremium { showPremium = true; return }
            spek.turbo.toggle()
            if spek.turbo { spek.playbackSpeed = 1.0 }
        }) {
            HStack {
                Text("Turbo (1.25x)")
                if spek.turbo { Image(systemName: "checkmark") }
                if !entitlementManager.hasPremium {
                    Image(systemName: "crown.fill").foregroundColor(.purple).font(.caption)
                }
            }
        }
    }

    private var wideVoiceSubtitle: String? {
        // Only a readable name; a raw identifier is not worth showing.
        let name = selectedVoiceName
        if CloudVoiceID.isCloud(name) {
            return ElevenLabsAccount.shared.name(forTag: name).map { "\($0) · ElevenLabs" } ?? "ElevenLabs"
        }
        return (name.isEmpty || name.contains(".") || name.contains("|")) ? nil : name
    }

    @ViewBuilder private var wideLogoHeader: some View {
        if !isCompactHeight {
            HStack(spacing: 8) {
                Image(uiImage: #imageLiteral(resourceName: "Logo.png")).resizable().scaledToFit()
                    .frame(maxWidth: 44, maxHeight: 44)
                Text("Mi Speaks")
                    .font(.title)
                    .accessibilityIdentifier("reader.title")
            }
            .frame(maxWidth: .infinity)
            .overlay(alignment: .trailing) { plansButton }
        }
    }

    @ViewBuilder func wideControls(tile: CGFloat) -> some View {
        VStack(spacing: 8) {
            // Add text
            VStack(spacing: 8) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                    Button {
                        if !spek.speech.isEmpty && currentSpeechIsSaved {
                            speechesManager.update(id: spek.speechId, speech: spek.speech)
                        }
                        self.speechesView.toggle()
                    } label: {
                        WideTileLabel(title: "Library", symbol: "list.bullet.rectangle.portrait", height: tile, horizontal: true)
                    }
                    .accessibilityIdentifier("reader.library")

                    Button { self.openFile.toggle() } label: {
                        WideTileLabel(title: "Import PDF", symbol: "doc.richtext", height: tile, horizontal: true)
                    }
                    .accessibilityIdentifier("reader.importPDF")

                    PhotosPicker(selection: $selectedItems, matching: .images, photoLibrary: .shared()) {
                        WideTileLabel(title: "Scan Text from Images", symbol: "text.viewfinder", height: tile, horizontal: true)
                    }
                    .accessibilityIdentifier("reader.scanText")

                    if !spek.speech.isEmpty {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { self.editText.toggle() }
                            if self.editText {
                                cursorPosition = spek.playbackPosition
                                focused = true
                                speechSelected = false
                                didStartEditing = true
                            } else {
                                spek.setup()
                                spek.playbackPosition = cursorPosition
                                spek.currentSentenceIndex = spek.findSentenceIndex(for: cursorPosition)
                                spek.updateVisibleSentences()
                                didStartEditing = false
                            }
                        } label: {
                            WideTileLabel(
                                title: "Edit Mode",
                                symbol: editText ? "text.alignleft" : "square.and.pencil", height: tile, horizontal: true)
                        }
                        .accessibilityAddTraits(editText ? .isSelected : [])
                        .accessibilityIdentifier("reader.editToggle")
                        .uiTestValue(editText ? "editing" : "reading")
                    }
                }
                .buttonStyle(.plain)
                Button(role: .destructive) {
                    spek.speech = ""
                    spek.playbackPosition = 0
                    cursorPosition = 0
                    editText = true
                    focused = true
                    didStartEditing = true
                    speechSelected = false
                } label: {
                    Label("Clear Text", systemImage: "trash")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 28)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(.red)
                .accessibilityIdentifier("reader.clear")
            }

            Spacer(minLength: 4)

            // Voice
            VStack(spacing: 8) {
                wideHeader("Voice")
                HStack(spacing: 8) {
                Button { showVoicePicker = true } label: {
                    WideTileLabel(title: "Select Voice", symbol: "voiceover", subtitle: wideVoiceSubtitle,
                                  height: tile, horizontal: true)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("reader.voicePicker")
                if !spek.isSpeaking && !spek.isPaused {
                    Menu {
                        speedMenuItems
                    } label: {
                        WideTileLabel(
                            title: "Playback Speed",
                            symbol: spek.turbo ? "bolt.fill" : "gauge",
                            subtitle: spek.turbo ? nil
                                : (spek.playbackSpeed != 1.0 ? String(format: "%gx", spek.playbackSpeed) : nil),
                            height: tile, horizontal: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Playback Speed")
                    .accessibilityIdentifier("reader.speedMenu")
                    .uiTestValue(spek.turbo ? "turbo" : String(format: "%gx", spek.playbackSpeed))
                }
                }
                voiceStatus(prominentPrepare: true)
            }

            Spacer(minLength: 4)

            // Playback
            VStack(spacing: 8) {
                wideHeader("Playback")
                Button {
                    if spek.isSpeaking && !spek.isPaused {
                        spek.stop()
                    } else if spek.isPaused {
                        spek.resume()
                    } else {
                        if self.editText { spek.setup() }
                        self.editText = false
                        spek.speak(selectedVoiceName)
                    }
                } label: {
                    Label(spek.isSpeaking ? "Pause" : "Play",
                          systemImage: spek.isSpeaking ? "pause.fill" : "play.fill")
                        .font(.title3.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("reader.playPause")
                .uiTestValue(spek.isPaused ? "paused" : (spek.isSpeaking ? "playing" : "stopped"))

                HStack(spacing: 6) {
                    if !spek.isSpeaking && !spek.isPaused {
                        if spek.isExporting {
                            VStack(spacing: 4) {
                                ProgressView(value: spek.exportProgress)
                                Text("\(Int(spek.exportProgress * 100))%").font(.caption)
                            }
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity, minHeight: tile, maxHeight: tile)
                            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16))
                            .contentShape(Rectangle())
                            .onTapGesture { showCancelExportAlert = true }
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityIdentifier("reader.exportProgress")
                        } else {
                            Button {
                                if !entitlementManager.hasPremium { showPremium = true; return }
                                spek.share(
                                    selectedVoiceName,
                                    fileURL: FileManager().temporaryDirectory.appendingPathComponent(
                                        "Mi-Speaks-" + Date().ISO8601Format().replacingOccurrences(of: ":", with: "-") + ".m4a")
                                )
                            } label: {
                                WideTileLabel(title: "Export to audio", symbol: "square.and.arrow.up", height: tile)
                            }
                            .accessibilityIdentifier("reader.export")
                        }
                    }
                    if pdfStructure == nil, currentSpeechIsSaved, !spek.speech.isEmpty {
                        Button { attachPDF = true } label: {
                            WideTileLabel(title: "Attach the original PDF", symbol: "doc.badge.plus", height: tile)
                        }
                        .accessibilityIdentifier("reader.attachPDF")
                    }
                    if pdfStructure != nil {
                        Button { showPageView.toggle() } label: {
                            if showPageView {
                                WideTileLabel(title: "Text", symbol: "text.alignleft", height: tile)
                            } else {
                                VStack(spacing: 2) {
                                    Image(systemName: "doc.richtext.fill").font(.body)
                                    Text(verbatim: "PDF").font(.caption2.weight(.semibold))
                                }
                                .frame(maxWidth: .infinity, minHeight: tile, maxHeight: tile)
                                .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 16))
                                .contentShape(RoundedRectangle(cornerRadius: 16))
                            }
                        }
                        .accessibilityIdentifier("reader.pageViewToggle")
                        .uiTestValue(showPageView ? "pages" : "text")
                        if pdfStructure?.chapters.isEmpty == false {
                            Button { showChapters = true } label: {
                                WideTileLabel(title: "Chapters", symbol: "list.bullet.indent", height: tile)
                            }
                            .accessibilityIdentifier("reader.chapters")
                        }
                    }
                    Button { self.showHelp.toggle() } label: {
                        WideTileLabel(title: "Help", symbol: "questionmark.circle", height: tile)
                    }
                    .accessibilityIdentifier("reader.help")
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxHeight: .infinity)
    }
}
