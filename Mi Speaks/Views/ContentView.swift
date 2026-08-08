//
//  ContentView.swift
//  Mi Speaks
//
//  Created by Blaine Miller on 7/15/23.
//

import SwiftUI
import PhotosUI
import Combine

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
    @AppStorage(SpeakEasy.selectedVoiceDefaultsKey) private var selectedVoiceName: String = ""
    @SceneStorage("ContentView.playbackPosition") private var savedPlaybackPosition: Int = 0
    @SceneStorage("ContentView.currentSpeechId") private var savedSpeechId: String = ""
    
    var body: some View {
        VStack {
            HStack {
                Image(
                    uiImage: #imageLiteral(resourceName: "Logo.png")).resizable().scaledToFit()
                    .frame(maxWidth: 75)
                Text("Mi Speaks")
                    .font(.largeTitle)
            }
            .font(.title)
            HStack {
                Spacer()
                Button {
                    if !entitlementManager.hasPremium {
                        showPremium = true
                        return
                    }
                    // Save current speech before opening manager to prevent data loss
                    if entitlementManager.hasPremium && !spek.speech.isEmpty {
                        speechesManager.update(id: spek.speechId, speech: spek.speech)
                    }
                    self.speechesView.toggle()
                } label: {
                    Image(systemName: "list.bullet.rectangle.portrait")
                }.padding(10).glassEffect(.regular, in: .circle)
                Spacer()
                Button {
                    self.openFile.toggle()
                } label: {
                    Image(systemName: "doc.richtext")
                }.padding(10).glassEffect(.regular, in: .circle)
                Spacer()
                PhotosPicker(
                    selection: $selectedItems,
                    matching: .images,
                    photoLibrary: .shared()
                ) {
                    Image(systemName: "text.viewfinder")
                }.padding(10).glassEffect(.regular, in: .circle)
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
                    }.padding(10).glassEffect(.regular, in: .circle)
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
                }.padding(10).glassEffect(.regular, in: .circle)
                Spacer()
            }
            .font(.title)
            if !self.editText && !spek.speech.isEmpty {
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
                                }
                            }
                            .padding()
                            }.disabled(true).scrollClipDisabled(true)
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
                        Slider(value: $spek.sliderPosition, in: 0...1) { editing in
                            if !editing && !spek.isSpeaking {
                                spek.setPlaybackPosition(percentage: spek.sliderPosition)
                            }
                        }
                        .disabled(spek.isSpeaking || spek.isPaused)
                        
                        HStack {
                            Text("Sentence \(spek.currentSentenceIndex + 1)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Spacer()
                            Text("\(Int(spek.sliderPosition * 100))%")
                                .font(.caption)
                                .foregroundColor(.secondary)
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
                }).padding(10).glassEffect(.regular, in: .circle)
                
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
                                    Text("\(speed, specifier: "%.2g")x")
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
                            Text("\(spek.playbackSpeed, specifier: "%.2g")x")
                                .font(.body)
                        } else {
                            Image(systemName: "gauge")
                        }
                    }.padding(10).glassEffect(.regular, in: .circle)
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
                        }).padding(10).glassEffect(.regular, in: .circle)
                    }
                    Spacer()
                    Button(action: {
                        showVoicePicker = true
                    }) {
                        Image(systemName: "voiceover")
                    }.padding(10).glassEffect(.regular, in: .circle)
                }
                Spacer()
                Button {
                    self.showHelp.toggle()
                } label: {
                    Image(systemName: "questionmark.circle")
                }.padding(10).glassEffect(.regular, in: .circle)
            }
            .font(.title)
        }
        .onAppear {
            // Verify entitlements against StoreKit on launch
            Task {
                await entitlementManager.verifyEntitlements()
            }

            // Fetch voices only on appear, not continuously
            spek.fetchPersonalVoices()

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
        }
        .onChange(of: selectedVoiceName) { _, newName in
            // Instant: mid-speech, the current sentence restarts in the new
            // voice (also fires when the Set Voice intent writes defaults).
            spek.applyVoiceChange(named: newName)
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                // Re-verify entitlements against StoreKit on every activation
                // to prevent tampering with the cached UserDefaults boolean
                Task {
                    await entitlementManager.verifyEntitlements()
                }

                let queuedSpeeches = spek.processSpeechQueue()
                if !queuedSpeeches.isEmpty {
                    if entitlementManager.hasPremium {
                        // Create a speech for each queued item
                        var lastSpeech: Speech? = nil
                        for speech in queuedSpeeches {
                            lastSpeech = self.speechesManager.add(speech: speech)
                        }

                        // Show the most recently added speech
                        if let lastSpeech = lastSpeech {
                            self.speechesManager.selectedSpeach = self.speechesManager.find(id: lastSpeech.id)
                            spek.speech = queuedSpeeches.last!
                            spek.playbackPosition = lastSpeech.playbackPosition
                            spek.speechId = lastSpeech.id
                            // Update cursor position to match playback position
                            cursorPosition = lastSpeech.playbackPosition
                            // Force refresh reader view with imported speech
                            spek.setup()
                            spek.stop()
                            // Ensure we're in reader mode for imported speech
                            self.editText = false
                        }
                    } else {
                        // For non-premium users, truncate BEFORE setting to prevent showing full text
                        var importedSpeech = queuedSpeeches.last!
                        if importedSpeech.count > 255 {
                            importedSpeech = String(importedSpeech.prefix(254))
                            // Show premium prompt after a brief delay
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                self.showPremium = true
                            }
                        }
                        spek.speech = importedSpeech
                        // Reset position for non-premium users
                        spek.playbackPosition = 0
                        cursorPosition = 0
                        // Force refresh reader view with imported speech
                        spek.setup()
                        spek.stop()
                        // Start in editor mode so user can see/edit the truncated text
                        self.editText = true
                        self.focused = true
                    }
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
        .sheet(isPresented: $speechesView, content: {
            SpeechesView(spek: spek, speechSelected: $speechSelected, editText: $editText).environmentObject(self.speechesManager)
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
        .onChange(of: entitlementManager.hasPremium) { _, hasPremium in
            if hasPremium {
                showPremium = false
            }
        }
        .sheet(isPresented: $showHelp, content: {
            HelpView()
        })
        .sheet(isPresented: $showVoicePicker) {
            VoicePickerView(spek: spek, selectedVoice: $selectedVoiceName)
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
        .fileImporter( isPresented: $openFile, allowedContentTypes: [.pdf], allowsMultipleSelection: false, onCompletion: {
            (result) in
            switch result {
            case .success(let url):
                var extractedText = prep.pdf(file: url.first!)
                // Truncate BEFORE setting for non-premium users
                if !entitlementManager.hasPremium && extractedText.count > 255 {
                    extractedText = String(extractedText.prefix(254))
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        self.showPremium = true
                    }
                }
                spek.speech = extractedText
                spek.playbackPosition = 0
                cursorPosition = 0
                spek.setup()
                editText = true
                focused = true
                if entitlementManager.hasPremium {
                    let newSpeech = speechesManager.add(speech: spek.speech)
                    spek.speechId = newSpeech.id
                }
            case .failure(let error):
                Swift.print(error)
            }
        })
        .onChange(of: selectedItems) {
            Task {
                var accumulatedText = ""
                for item in selectedItems {
                    await withCheckedContinuation { continuation in
                        Task {
                            if let data = try? await item.loadTransferable(type: Data.self), let uiImage = UIImage(data: data), let image = uiImage.cgImage {
                                prep.image(image) { text in
                                    accumulatedText += text
                                    continuation.resume()
                                }
                            } else {
                                continuation.resume()
                            }
                        }
                    }
                }

                // Truncate BEFORE setting for non-premium users
                await MainActor.run {
                    var finalText = accumulatedText
                    if !entitlementManager.hasPremium && finalText.count > 255 {
                        finalText = String(finalText.prefix(254))
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            self.showPremium = true
                        }
                    }
                    spek.speech = finalText
                    spek.playbackPosition = 0
                    cursorPosition = 0
                    spek.setup()
                    editText = true
                    focused = true

                    if entitlementManager.hasPremium {
                        let newSpeech = speechesManager.add(speech: spek.speech)
                        spek.speechId = newSpeech.id
                    }
                }
            }
        }
        .onChange(of: spek.speech) { _, newSpeech in
            self.speechesView = false

            if !entitlementManager.hasPremium && spek.speech.count > 255 {
                spek.speech = String(spek.speech.prefix(254))
                self.showPremium = true
            }
            if self.speechSelected && !self.editText {
                // Only switch to reader mode if:
                // 1. A speech was selected from saved list (speechSelected = true)
                // 2. AND we're not currently in edit mode (editText = false)
                self.speechSelected = false
                // Update cursor position to match playback position when speech is selected
                cursorPosition = spek.playbackPosition
                spek.setup()
                spek.stop()
            } else if entitlementManager.hasPremium && !didStartEditing {
                // Only update saved speech if user is not actively typing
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
            // Save position for premium users
            if entitlementManager.hasPremium {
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
            if entitlementManager.hasPremium {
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
            if entitlementManager.hasPremium, spek.isSpeaking, !spek.isPaused {
                pushResumeWidgetSnapshot()
            }
        }
        .padding()
        .tint(.accentColor)
        .onAppear {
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
        // Restore the correct speech and playback position for premium users
        if entitlementManager.hasPremium {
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
            }
        } else {
            // For non-premium users, restore from SceneStorage  
            if savedPlaybackPosition > 0 && spek.playbackPosition == 0 {
                spek.playbackPosition = savedPlaybackPosition
            }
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
    @StateObject private var previewer = VoicePreviewer()
    @AppStorage(SpeakEasy.showAllLanguagesDefaultsKey) private var showAllLanguages = false

    var body: some View {
        NavigationView {
            List {
                Section {
                    Toggle("Show All Languages", isOn: $showAllLanguages)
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
                                            Text(voice.name)
                                                .foregroundColor(.primary)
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
                                Button(action: {
                                    previewer.preview(voice: voice)
                                }) {
                                    Image(systemName: "speaker.wave.2.circle.fill")
                                        .font(.title2)
                                        .foregroundColor(.accentColor)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Preview \(voice.name)")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Select Voice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
            .onChange(of: showAllLanguages) { _, _ in
                spek.refilterVoices()
            }
            .onDisappear {
                previewer.stop()
            }
        }
    }
}
