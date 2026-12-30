//
//  Speaker.swift
//  Mi Speaks
//
//  Created by Blaine Miller on 7/16/23.
//

import AVFoundation
import AVKit
import os
import MediaPlayer
import UIKit
import SwiftUI

struct SentenceSegment: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let range: NSRange
    var currentWordRange: NSRange?
    var isActive: Bool = false
    
    static func == (lhs: SentenceSegment, rhs: SentenceSegment) -> Bool {
        return lhs.id == rhs.id && 
               lhs.currentWordRange?.location == rhs.currentWordRange?.location &&
               lhs.currentWordRange?.length == rhs.currentWordRange?.length &&
               lhs.isActive == rhs.isActive
    }
}

private let engineLog = Logger(subsystem: "com.blaineam.Mi-Speaks", category: "engine")

@MainActor
internal final class SpeakEasy: NSObject, ObservableObject {
    /// Shared engine so App Intents (Play/Pause/SetVoice/SetSpeed) drive the
    /// same synthesizer instance the UI observes.
    static let shared = SpeakEasy()

    /// UserDefaults key for the selected voice name (readable by intents).
    nonisolated static let selectedVoiceDefaultsKey = "MiSpeaks.SelectedVoice"
    /// UserDefaults key for the persisted playback speed.
    static let playbackSpeedDefaultsKey = "MiSpeaks.PlaybackSpeed"
    /// UserDefaults key for the picker's "Show All Languages" toggle.
    nonisolated static let showAllLanguagesDefaultsKey = "MiSpeaks.ShowAllLanguageVoices"

    internal var errorDescription: String? = nil
    @Published var speech: String = ""
    @Published var speechId: UUID = UUID()

    internal var totalCharacters: Int = 0
    @Published var currentWordRange: NSRange?

    // Track listening time for app store rating
    private var currentSessionStartTime: Date?
    private var cumulativeListeningTime: TimeInterval {
        get {
            return UserDefaults.standard.double(forKey: "MiSpeaks_CumulativeListeningTime")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "MiSpeaks_CumulativeListeningTime")
        }
    }
    /// One listen, from the first word until reading stops or pauses, whichever voice reads it.
    private var listen = ListenClock()

    /// Counts a real listen, paid or free, then asks everyone for a review the same way: only once reading has
    /// ended with the app on screen, never on a pause and never near the plans offer.
    private func listeningChanged() {
        #if !targetEnvironment(appExtension)
        guard let seconds = listen.update(speaking: isSpeaking), seconds >= PlansOffer.listen else { return }
        AppStoreRatingManager.shared.incrementSignificantActionCount()
        PlansOffer.listened(for: seconds)
        // The engines set isSpeaking and isPaused one after the other, so look again once both are settled.
        Task { @MainActor [weak self] in
            guard let self, !self.isSpeaking, !self.isPaused,
                  UIApplication.shared.applicationState == .active,
                  PlansOffer.center.policy.mayAskForReview else { return }
            AppStoreRatingManager.shared.requestReviewIfAppropriate()
        }
        #endif
    }
    
    // Sentence-based lazy loading
    private var allSentences: [String] = []
    private var sentenceRanges: [NSRange] = []

    // MARK: - Studio Voices (clip playback)
    //
    // A neural voice cannot be spoken live: Metal work from a backgrounded app
    // is killed, so the audio has to be rendered to disk ahead of the playhead
    // and played as files. That is a different transport from
    // AVSpeechSynthesizer, so it lives in ClipPlayer and this class routes to
    // it — the live path below is untouched, and is still the default.
    //
    // Everything here is created lazily on first Studio use, so a session that
    // never selects a Studio voice never constructs the engine and never
    // touches MLX.

    /// True while the current playback is going through rendered clips.
    private var isUsingClips = false
    /// Set when clip playback has nothing left to play and cannot render more
    /// (in practice: the app was backgrounded before the buffer filled).
    @Published var studioAudioRanOut = false

    /// Set when listening carried on in a system voice because a Studio voice
    /// couldn't be generated with the screen off: the Studio voice it stood in
    /// for, and the system voice that did. The reader offers to prepare the
    /// document so it doesn't happen again.
    @Published var studioFallback: (studio: String, system: String)?
    /// True while the Studio engine is loading weights and compiling Metal
    /// kernels. This is the 4.8s-on-first-install cost plus a 310 MB weight
    /// load plus a 12 MB lexicon parse, and it used to land on the user's
    /// first tap of Play — which read as "ten seconds of nothing happened".
    @Published var isPreparingStudioVoice = false
    private var hasWarmedStudio = false

    private lazy var studioEngine: SpeechEngine = StudioEngine.shared

    // ElevenLabs voices play through the same clip transport with their own
    // buffer. Audio costs credits by the character, so it stays only a little
    // ahead of the listener rather than ten minutes ahead.
    private var cloudEngine: ElevenLabsSpeechEngine { .shared }
    private lazy var cloudClipPlayer: ClipPlayer = {
        let buffer = RenderAheadBuffer(
            engine: cloudEngine,
            directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("cloud-clips", isDirectory: true),
            configuration: Self.cloudBufferConfiguration
        )
        return ClipPlayer(buffer: buffer, callbacks: clipCallbacks())
    }()
    /// The passage being heard and at most two after it.
    nonisolated static var cloudBufferConfiguration: RenderAheadBuffer.Configuration {
        .init(lookaheadSeconds: 20, maxClipsAhead: 3, retainBehind: 2)
    }
    /// Whichever clip player is in use, while `isUsingClips`.
    private var activeClipPlayer: ClipPlayer?

    /// Why an ElevenLabs voice stopped reading, and the system voice that took
    /// over, if one did. The reader shows it.
    @Published var cloudVoiceProblem: String?
    private lazy var clipPlayer: ClipPlayer = {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("studio-clips", isDirectory: true)
        let buffer = RenderAheadBuffer(
            engine: studioEngine,
            directory: directory,
            // Deep on purpose. Rendering stops the moment the app leaves the
            // foreground, so whatever is buffered when the screen locks is all
            // the audio there will ever be. At the measured RTF of ~0.33 the
            // buffer fills about three times faster than it drains, so this
            // fills while the user reads rather than making them wait.
            configuration: .init(lookaheadSeconds: 600, maxClipsAhead: 300, retainBehind: 2)
        )
        // Resume rendering when the app comes back to the foreground.
        // Without this the buffer stops on the first background trip and NEVER
        // restarts, because nothing tells it that rendering became legal
        // again — which reads as "Studio voices stop working after a while".
        ForegroundState.shared.onChange = { [weak buffer] _ in
            buffer?.engineAvailabilityChanged()
        }
        return ClipPlayer(buffer: buffer, callbacks: clipCallbacks())
    }()
    @Published var visibleSentences: [SentenceSegment] = []
    /// Also watched for the lock screen's title, which names the passage in a
    /// document without chapters.
    @Published var currentSentenceIndex: Int = 0 {
        didSet { if currentSentenceIndex != oldValue { refreshNowPlayingIfChanged() } }
    }
    @Published var currentWordInSentence: NSRange?
    @Published var visibleSentenceCount = 20 // Dynamic based on screen size
    private let synthesizer: AVSpeechSynthesizer = AVSpeechSynthesizer()
    // Initialize empty, will be populated asynchronously to avoid startup spam
    private var usableVoices: [AVSpeechSynthesisVoice] = []
    // Published so pickers update the moment the async fetch (or a
    // personal-voice authorization grant) lands — no fixed-delay caching.
    @Published private(set) var cachedVoiceNames: [String] = []
    // Cache default voice to avoid creating new instances repeatedly
    private var defaultVoice: AVSpeechSynthesisVoice?
    @Published var isSpeaking: Bool = false { didSet { listeningChanged() } }
    @Published var isPaused: Bool = false
    @Published var isStopping: Bool = false
    @Published var isShowingSpeakingErrorAlert: Bool = false
    /// Watched for the lock screen's title, so a chapter that begins
    /// mid-passage is noticed as the words reach it, not a passage late.
    @Published var playbackPosition: Int = 0 {
        didSet { if playbackPosition != oldValue { refreshNowPlayingIfChanged() } }
    }
    private var initialPosition: Int = 0
    @Published var cursorPercentage: Int?
    @Published var exportProgress: Float = 0.0
    @Published var isExporting: Bool = false
    nonisolated(unsafe) private var shouldCancelExport: Bool = false
    @Published var sliderPosition: Float = 0.0
    @Published var attributedSpeech: AttributedString?

    /// Non-nil when the Studio voice data did not load properly, so speech
    /// will skip or mispronounce words.
    ///
    /// The reader has no other way to tell: a missing dictionary and a badly
    /// written document produce the same symptom — words that are simply not
    /// spoken — so without this the app looks broken in a way that reads as
    /// the user's fault. English and diagnostic on purpose; it is the detail
    /// someone pastes into a support email.
    @Published private(set) var speechDataProblem: String?

    @Published var turbo = false
    /// Studio playback changes speed on the PLAYER (pitch-corrected), never by
    /// re-rendering — a filled buffer cost real compute.
    private func applyClipRate() {
        guard isUsingClips else { return }
        activeClipPlayer?.set(rate: turbo ? turboConstant : playbackSpeed)
    }

    @Published var playbackSpeed: Float = 1.0 {
        didSet {
            UserDefaults.standard.set(playbackSpeed, forKey: Self.playbackSpeedDefaultsKey)
        }
    }

    private var lastUsedVoice: String?;

    @Published var playedCount: Int = 0
    
    /// The sentence the read head is on (feeds the widget's read-along face).
    var currentSentenceText: String? {
        guard allSentences.indices.contains(currentSentenceIndex) else { return nil }
        return allSentences[currentSentenceIndex]
    }

    /// Invalidation token for the deferred sentence-chain hop in didFinish:
    /// stop() bumps it so a stale closure scheduled before the stop can never
    /// speak (the stop→quick-replay double-enqueue, i.e. the "repeats a
    /// sentence" bug).
    private var chainToken = 0

    func calcPlaybackPercentage() -> Int {
        guard self.speech.count > 0 else {
            return 0
        }
        let percent = Int(
            (
                Double(
                    self.playbackPosition
                )
                /
                Double(
                    self.speech.count
                )
            )
            *
            100
        )
        return min(percent, 100)
    }
    
    private var turboConstant: Float = 1.25
    public var availablePlaybackSpeeds: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
    
    public var voiceNames: [String] {
        // Return cached names to avoid repeated map operations
        return cachedVoiceNames
    }

    override init() {
        super.init()
        // No longer using window size for continuous text
        self.speech = ADadta.shared.string("Mi-Speaks-Speech") ?? ""
        // App Store screenshot automation (gated; never set in normal builds):
        // load fictional sample copy so the editor is populated, never the user's
        // own saved text. See ScreenshotMode.
        if ScreenshotMode.isActive {
            self.speech = ScreenshotMode.sampleCopy
        }
        // Do NOT drain the share queue here. This used to call
        // processSpeechQueue() and discard the result: on a cold launch — the
        // normal case after sharing from another app — whatever was shared was
        // deleted before the reader looked for it. The reader drains it when
        // the scene becomes active.
        self.setup()
        self.synthesizer.delegate = self

        // Create the default voice once to avoid repeated creation — but NOT
        // on the main thread. `AVSpeechSynthesisVoice(language:)` goes out to
        // the accessibility voices service, and that call can block: in the
        // iOS Simulator it blocked here, inside init, on a dispatch semaphore
        // that never signalled, so the app never drew its first frame and
        // launched to a blank white screen. Resolve it in the background and
        // publish the result; `voiceByName` already copes with it being nil.
        let preferredLanguage = UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first ?? "en-US"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let resolved = AVSpeechSynthesisVoice(language: preferredLanguage)
            DispatchQueue.main.async { self?.defaultVoice = resolved }
        }

        // Restore persisted playback speed (kept in sync by the SetSpeed intent)
        let savedSpeed = UserDefaults.standard.float(forKey: Self.playbackSpeedDefaultsKey)
        if savedSpeed > 0 {
            self.playbackSpeed = savedSpeed
        }

        // Don't fetch voices on init - let the view trigger it on appear
    }

    /// Load a saved speech into the engine, ready to play (used by deep
    /// links, Spotlight activation, and App Intents).
    @discardableResult
    func load(speechID: UUID, manager: SpeechesManager = .shared) -> Bool {
        guard let meta = manager.getSpeech(id: speechID),
              let text = ADadta.shared.string("Mi-Speaks-Speech-" + speechID.uuidString) else {
            return false
        }
        if isSpeaking || isPaused {
            stop()
        }
        self.speech = text
        self.speechId = speechID
        self.playbackPosition = meta.playbackPosition
        self.setup()
        return true
    }
    
    /// Maximum characters accepted from the share extension per speech item.
    private static let maxQueueItemLength = 500_000

    func processSpeechQueue() -> [String] {
        guard let defaults = SharedPDFInbox.appGroupDefaults else {
            Swift.print("No Defaults found")
            return []
        }

        // Check for queued speeches
        if let queue = defaults.stringArray(forKey: "Mi-Speaks-Speech-Queue"), !queue.isEmpty {
            Swift.print("Processing \(queue.count) queued speech(es)")

            // Clear the queue
            defaults.removeObject(forKey: "Mi-Speaks-Speech-Queue")
            defaults.synchronize()

            // Enforce size limit on each item to prevent memory exhaustion
            return queue.map { item in
                if item.count > Self.maxQueueItemLength {
                    return String(item.prefix(Self.maxQueueItemLength))
                }
                return item
            }
        }

        // Fallback to old single-item method for backwards compatibility
        if let newSpeech: String = defaults.string(forKey: "Mi-Speaks-New-Speech") {
            defaults.removeObject(forKey: "Mi-Speaks-New-Speech")
            defaults.synchronize()
            if newSpeech.count > Self.maxQueueItemLength {
                return [String(newSpeech.prefix(Self.maxQueueItemLength))]
            }
            return [newSpeech]
        }

        return []
    }
    
    func fetchPersonalVoices() {
        // Use background queue to avoid blocking main thread and reduce log spam
        DispatchQueue.global(qos: .background).async {
            // First pass with the CURRENT authorization status so the picker
            // fills immediately; unauthorized personal voices are excluded
            // (never show a voice that can't actually speak).
            self.refreshUsableVoices(personalVoicesAllowed: VoiceCatalog.personalVoicesAuthorized)

            #if DEBUG
            // UI tests never raise the Personal Voice permission prompt.
            if UITestMode.isActive { return }
            #endif
            #if !targetEnvironment(macCatalyst)
            // Personal voice is only available on iOS, not on Mac Catalyst.
            // Authorization is PER DEVICE — request it here, before listing.
            if #available(iOS 17.0, *) {
                if !ProcessInfo.processInfo.isiOSAppOnMac {
                    AVSpeechSynthesizer.requestPersonalVoiceAuthorization() { status in
                        // Re-list with the user's answer (grants add the
                        // personal voices; denials keep them hidden).
                        self.refreshUsableVoices(personalVoicesAllowed: status == .authorized)
                    }
                }
            }
            #endif
        }
    }

    /// Rebuild the picker list: locale-filtered (unless "Show All Languages"
    /// is on), personal voices only when authorized, local voices first.
    /// Callable from any queue; publishes on main.
    nonisolated private func refreshUsableVoices(personalVoicesAllowed: Bool) {
        let filteredVoices = VoiceCatalog.displayVoices(
            from: AVSpeechSynthesisVoice.speechVoices(),
            localeIdentifier: VoiceCatalog.preferredLanguageIdentifier(),
            showAllLanguages: UserDefaults.standard.bool(forKey: Self.showAllLanguagesDefaultsKey),
            personalVoicesAllowed: personalVoicesAllowed
        )
        Task { @MainActor in
            self.usableVoices = filteredVoices
            self.cachedVoiceNames = filteredVoices.map { $0.name }
        }
    }

    /// Re-filter the already-authorized voice set (e.g. when the "Show All
    /// Languages" toggle flips).
    func refilterVoices() {
        DispatchQueue.global(qos: .userInitiated).async {
            self.refreshUsableVoices(personalVoicesAllowed: VoiceCatalog.personalVoicesAuthorized)
        }
    }
    
    internal func voiceByName(name: String) -> AVSpeechSynthesisVoice {
        // Use cached usableVoices instead of querying system every time
        if !usableVoices.isEmpty {
            return usableVoices.first(where: { voice in voice.name == name })
                ?? usableVoices.first
                ?? defaultVoice
                ?? AVSpeechSynthesisVoice(language: "en-US")!
        }

        // If voices haven't loaded yet, return cached default voice (created once in init)
        return defaultVoice
            ?? AVSpeechSynthesisVoice(language: "en-US")!
    }

    /// The filtered voice objects backing `voiceNames` (picker rows need
    /// language captions and preview targets, not just names).
    var pickerVoices: [AVSpeechSynthesisVoice] {
        return usableVoices
    }

    /// Apply a voice selection IMMEDIATELY: mid-speech, the current sentence
    /// restarts in the new voice (matching the watch behavior); otherwise the
    /// next utterance simply uses it. Without this, sentence chaining kept
    /// reading with `lastUsedVoice` until a manual stop + replay — the
    /// "voice change doesn't take" bug.
    func applyVoiceChange(named name: String) {
        guard !name.isEmpty else { return }
        prepareStudioVoiceIfNeeded(name)
        let wasActivelySpeaking = isSpeaking && !isPaused
        guard name != lastUsedVoice || !wasActivelySpeaking else { return }
        lastUsedVoice = name
        guard wasActivelySpeaking else { return }
        // Restart the current sentence with the new voice. The brief hop
        // lets the synthesizer deliver didCancel for the stopped utterance
        // before the replacement starts (same pattern as didFinish chaining).
        stop()
        let token = chainToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            // Token + state check: if anything else stopped/started playback
            // inside the hop, this restart is stale — speaking anyway would
            // double-enqueue the sentence.
            guard let self, token == self.chainToken, !self.isSpeaking else { return }
            self.speak(name)
        }
    }
    
    internal func setup() {
        ADadta.shared.store(self.speech, forKey: "Mi-Speaks-Speech")
        
        // Parse sentences synchronously to avoid race conditions
        self.totalCharacters = self.speech.count
        self.parseSentences()
        
        // Set current sentence index based on playback position
        if self.playbackPosition > 0 {
            self.currentSentenceIndex = findSentenceIndex(for: self.playbackPosition)
        }
        
        self.updateVisibleSentences()
        
        // Update slider position
        if self.totalCharacters > 0 {
            self.sliderPosition = Float(self.playbackPosition) / Float(self.totalCharacters)
        }
    }
    
    private func parseSentences() {
        // Shared parser keeps sentence indices identical across the reader,
        // the ExportSpeechSection intent, and the watch player.
        let parsed = SentenceParser.parse(speech)
        allSentences = parsed.map { $0.text }
        sentenceRanges = parsed.map { $0.range }
    }
    
    func updateVisibleSentences() {
        guard !allSentences.isEmpty else {
            visibleSentences = []
            return
        }
        
        let startIndex = max(0, currentSentenceIndex - visibleSentenceCount / 2)
        let endIndex = min(allSentences.count, startIndex + visibleSentenceCount)
        
        guard startIndex < endIndex else {
            visibleSentences = []
            return
        }
        
        visibleSentences = Array(startIndex..<endIndex).compactMap { index in
            guard index >= 0 && index < allSentences.count && index < sentenceRanges.count else {
                return nil
            }
            
            var segment = SentenceSegment(
                text: allSentences[index],
                range: sentenceRanges[index]
            )
            segment.isActive = (index == currentSentenceIndex)
            return segment
        }
    }

    internal func speak(_ voice: String) {
        #if STUDIO_TIMING
        StudioTiming.mark("PLAY pressed", voice)
        #endif
        do {
            // Reset stopping flag when starting playback
            self.isStopping = false

            if CloudVoiceID.isCloud(voice) {
                if ElevenLabsAccount.shared.canSpeak(
                    voice: voice,
                    hasPremium: EntitlementManager.userDefaults.bool(forKey: "hasPremium")
                ) {
                    cloudVoiceProblem = nil
                    cloudEngine.clearFailure()
                    try startClipPlayback(voice: voice)
                } else {
                    // Chosen, but no longer usable: no key, permission or
                    // Premium. Read on the device and say so.
                    if !fallBackFromCloudVoice(
                        voice, reason: String(localized: "This ElevenLabs voice isn't set up. Check it in the voice list.")
                    ) { throw String(localized: "This ElevenLabs voice isn't set up. Check it in the voice list.") }
                }
                return
            }

            // Studio voices take the clip path. Checked here rather than at
            // the call sites so every entry point — reader, intents, command
            // centre — routes the same way.
            if StudioVoiceSettings.canUse(
                voice: voice,
                hasPremium: EntitlementManager.userDefaults.bool(forKey: "hasPremium")
            ) {
                try startClipPlayback(voice: voice)
                return
            }
            
            // Ensure sentences are parsed before speaking
            if allSentences.isEmpty {
                self.parseSentences()
                if allSentences.isEmpty {
                    Swift.print("No sentences to speak")
                    return
                }
            }
            
            // Only find sentence index on initial start
            if !self.isSpeaking && !self.isPaused {
                currentSentenceIndex = findSentenceIndex(for: playbackPosition)
            }
            
            // Validate index bounds
            if currentSentenceIndex < 0 || currentSentenceIndex >= allSentences.count {
                Swift.print("Invalid sentence index: \(currentSentenceIndex), resetting to 0")
                currentSentenceIndex = 0 // Reset to beginning if invalid
                if allSentences.isEmpty {
                    return
                }
            }
            
            let currentSentence = allSentences[currentSentenceIndex]
            let utterance = AVSpeechUtterance(string: currentSentence)
            utterance.voice = voiceByName(name: voice)
            #if DEBUG
            if UITestMode.isActive { utterance.volume = 0 }   // silent UI tests
            #endif
            
            if turbo {
                utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * turboConstant)
            } else if playbackSpeed != 1.0 {
                utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * playbackSpeed)
            }
            
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            setupCommandCenter()
            
            self.lastUsedVoice = voice
            
            // Safely set initial position
            if currentSentenceIndex < sentenceRanges.count {
                self.initialPosition = sentenceRanges[currentSentenceIndex].location
            } else {
                self.initialPosition = 0
            }
            
            // Pre-highlight the next sentence BEFORE it starts speaking
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.updateVisibleSentences()
                // Mark the current sentence as active immediately
                if let index = self.visibleSentences.firstIndex(where: { $0.range.location == self.sentenceRanges[self.currentSentenceIndex].location }) {
                    self.visibleSentences[index].isActive = true
                }
            }
            
            self.synthesizer.speak(utterance)
        } catch let error {
            self.errorDescription = error.localizedDescription
            isShowingSpeakingErrorAlert.toggle()
        }
    }
    
    internal func findSentenceIndex(for position: Int) -> Int {
        guard !sentenceRanges.isEmpty else { return 0 }
        
        // Handle position at the very beginning
        if position <= 0 {
            return 0
        }
        
        // Find the sentence containing this position
        for (index, range) in sentenceRanges.enumerated() {
            if position >= range.location && position < range.location + range.length {
                return index
            }
        }
        
        // If position is beyond all ranges, return last valid index
        if position >= totalCharacters {
            return max(0, sentenceRanges.count - 1)
        }
        
        // Find the closest sentence
        for (index, range) in sentenceRanges.enumerated() {
            if position < range.location {
                return max(0, index - 1)
            }
        }
        
        return max(0, sentenceRanges.count - 1)
    }
    
    internal func share(_ voice: String, fileURL: URL) {
        // The exporter speaks with a system voice, and would quietly use one
        // here: a file in a different voice from the one chosen.
        if CloudVoiceID.isCloud(voice) {
            errorDescription = String(localized: "Audio export isn't available with ElevenLabs voices. Choose another voice to export.")
            isShowingSpeakingErrorAlert = true
            return
        }
        // All exports go through the chunked path: it waits for synthesis to
        // finish before sharing, shows the progress UI, and the final merge
        // encodes into the container implied by fileURL's extension (.m4a →
        // AAC). The old single-utterance path presented the share sheet
        // before synthesis completed and wrote CAF data into a .m4a name.
        self.setup()
        shareChunked(voice, fileURL: fileURL)
    }
    
    private func shareChunked(_ voice: String, fileURL: URL) {
        // Snapshot everything the export needs while still on the main actor.
        // `@Published` state (turbo, playbackSpeed) and the voice list must not
        // be read from the export queue.
        let resolvedVoice = voiceByName(name: voice)
        let sentences = allSentences
        let rate: Float = turbo
            ? min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * turboConstant)
            : (playbackSpeed != 1.0
                ? min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * playbackSpeed)
                : AVSpeechUtteranceDefaultSpeechRate)

        // Move off the main actor for audio processing
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TTS_Export_\(UUID().uuidString)")
            
            do {
                if #available(iOS 17.0, *), (resolvedVoice.voiceTraits.contains(.isPersonalVoice) ) {
                    throw String(localized: "Apple prohibts the use of your Personal Voice in this way.")
                }
                
                DispatchQueue.main.async {
                    self.isExporting = true
                    self.exportProgress = 0.0
                    self.shouldCancelExport = false
                }
                
                // Use the same processed sentences that playback uses
                // Join all sentences and then split into chunks to ensure consistency
                let fullProcessedText = sentences.joined(separator: " ")
                
                guard !fullProcessedText.isEmpty else {
                    throw String(localized: "No processed text available for export")
                }
                
                // Use much smaller chunks to avoid memory issues
                let chunks = fullProcessedText.split(by: 5_000) // Smaller chunks for memory efficiency
                
                Swift.print("Export using processed text: \(fullProcessedText.count) characters")
                Swift.print("Export creating \(chunks.count) chunks")
                try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                
                var chunkFiles: [URL] = []
                
                // Process chunks more efficiently
                for (index, chunk) in chunks.enumerated() {
                    // Check for cancellation
                    if self.shouldCancelExport {
                        Swift.print("Export cancelled by user")
                        throw String(localized: "Export cancelled by user")
                    }
                    
                    // Update progress at the start of each chunk
                    Swift.print("Processing chunk \(index + 1) of \(chunks.count)")
                    
                    let chunkURL = tempDir.appendingPathComponent("chunk_\(index).caf")

                    autoreleasepool {
                        let utterance = AVSpeechUtterance(string: chunk)
                        utterance.voice = resolvedVoice
                        utterance.rate = rate
                        
                        try? FileManager.default.removeItem(at: chunkURL)
                        var chunkOutput: AVAudioFile?
                        var bufferCount = 0
                        var isComplete = false
                        
                        // Create a new synthesizer for this chunk to avoid memory buildup
                        let chunkSynthesizer = AVSpeechSynthesizer()
                        
                        // Use the chunk synthesizer with polling
                        chunkSynthesizer.write(utterance) { buffer in
                            guard let pcmBuffer = buffer as? AVAudioPCMBuffer else {
                                isComplete = true
                                return
                            }
                            
                            // Only process buffers with actual audio data
                            // This prevents the AVAudioBuffer warning about 0 mDataByteSize
                            if pcmBuffer.frameLength > 0 && pcmBuffer.frameCapacity > 0 {
                                bufferCount += 1
                                do {
                                    if chunkOutput == nil {
                                        chunkOutput = try AVAudioFile(
                                            forWriting: chunkURL,
                                            settings: pcmBuffer.format.settings,
                                            commonFormat: .pcmFormatFloat32,
                                            interleaved: false
                                        )
                                    }
                                    try chunkOutput?.write(from: pcmBuffer)
                                } catch {
                                    Swift.print("Error writing buffer \(bufferCount) of chunk \(index): \(error)")
                                    isComplete = true
                                }
                            } else if pcmBuffer.frameLength == 0 {
                                // End of utterance reached
                                isComplete = true
                            }
                        }
                        
                        // Wait with shorter timeout for smaller chunks
                        let startTime = Date()
                        while !isComplete && Date().timeIntervalSince(startTime) < 10 { // 10 sec timeout
                            Thread.sleep(forTimeInterval: 0.01) // 10ms polling
                        }
                        
                        if !isComplete {
                            Swift.print("Timeout writing chunk \(index) after \(bufferCount) buffers")
                        }

                        // Force close the output file to ensure data is flushed and memory is released
                        chunkOutput = nil
                    } // End autoreleasepool
                    
                    // Verify file was written
                    if FileManager.default.fileExists(atPath: chunkURL.path) {
                        do {
                            let attributes = try FileManager.default.attributesOfItem(atPath: chunkURL.path)
                            let fileSize = attributes[.size] as? Int64 ?? 0
                            if fileSize > 0 {
                                chunkFiles.append(chunkURL)
                                Swift.print("Chunk \(index + 1)/\(chunks.count) written successfully: \(fileSize) bytes")
                            } else {
                                Swift.print("Chunk \(index) is empty")
                            }
                        } catch {
                            Swift.print("Error checking chunk \(index) size: \(error)")
                        }
                    } else {
                        Swift.print("Failed to write chunk \(index)")
                    }
                    
                    // Update progress after every chunk for better responsiveness
                    let progress = Float(index + 1) / Float(chunks.count) * 0.8
                    DispatchQueue.main.async {
                        self.exportProgress = progress
                    }
                    
                    // Small delay between chunks to allow memory cleanup
                    Thread.sleep(forTimeInterval: 0.1) // Allow memory to be released
                }
                
                // Merge all chunk files if we have any
                if !chunkFiles.isEmpty {
                    Swift.print("Starting merge of \(chunkFiles.count) audio chunks")
                    self.mergeAudioFilesSync(chunkFiles, outputURL: fileURL)
                } else {
                    throw String(localized: "No audio chunks were generated")
                }
                
                // Cleanup
                try? FileManager.default.removeItem(at: tempDir)
                
                DispatchQueue.main.async {
                    self.exportProgress = 1.0
                    self.isExporting = false
                }
                
                // Verify final file exists and has content
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
                    let fileSize = attributes[.size] as? Int64 ?? 0
                    Swift.print("Final audio file size: \(fileSize) bytes")
                    
                    if fileSize > 0 {
                        DispatchQueue.main.async {
                            Self.presentShareSheet(for: fileURL)
                        }
                    } else {
                        throw String(localized: "Generated audio file is empty")
                    }
                } else {
                    throw String(localized: "Failed to generate audio file")
                }
                
            } catch let error {
                // Clean up on cancellation or error
                if self.shouldCancelExport {
                    // Cleanup temp files if cancelled
                    try? FileManager.default.removeItem(at: tempDir)
                }
                
                DispatchQueue.main.async {
                    if !self.shouldCancelExport {
                        self.errorDescription = error.localizedDescription
                        self.isShowingSpeakingErrorAlert = true
                    }
                    self.isExporting = false
                    self.exportProgress = 0.0
                    self.shouldCancelExport = false
                }
            }
        }
    }
    
    /// Hand the exported file to the share sheet. On iPad the sheet is a
    /// popover, and UIKit throws (an uncaught NSException — the app quit the
    /// moment every iPad export finished) when a popover has no source view,
    /// so it is anchored to the presenting view; it is also presented from
    /// whatever is on top, not the root, which may already be presenting.
    @MainActor
    static func presentShareSheet(for fileURL: URL) {
        let activityVC = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first
        guard var presenter = window?.rootViewController else { return }
        while let presented = presenter.presentedViewController, !presented.isBeingDismissed {
            presenter = presented
        }
        if let popover = activityVC.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(
                x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 0, height: 0
            )
            popover.permittedArrowDirections = []
        }
        presenter.present(activityVC, animated: true)
    }

    func cancelExport() {
        shouldCancelExport = true
        Swift.print("User requested export cancellation")
    }
    
    /// Output settings for the merged export file. A `.m4a` destination gets
    /// AAC so the container matches the extension; anything else keeps the
    /// chunks' PCM format (CAF).
    nonisolated internal static func exportSettings(for outputURL: URL, processingFormat: AVAudioFormat) -> [String: Any] {
        guard outputURL.pathExtension.lowercased() == "m4a" else {
            return processingFormat.settings
        }
        return [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: processingFormat.sampleRate,
            AVNumberOfChannelsKey: processingFormat.channelCount,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
        ]
    }

    nonisolated internal func mergeAudioFilesSync(_ inputFiles: [URL], outputURL: URL) {
        do {
            try? FileManager.default.removeItem(at: outputURL)

            guard !inputFiles.isEmpty else {
                Swift.print("No input files to merge")
                return
            }

            // Get format from first file
            let firstFile = try AVAudioFile(forReading: inputFiles[0])
            let processingFormat = firstFile.processingFormat

            // Create output file; AVAudioFile picks the container from the
            // extension and converts the PCM buffers on write.
            let outputFile = try AVAudioFile(
                forWriting: outputURL,
                settings: Self.exportSettings(for: outputURL, processingFormat: processingFormat),
                commonFormat: processingFormat.commonFormat,
                interleaved: processingFormat.isInterleaved
            )
            
            // Merge all files with memory-efficient streaming
            for (index, inputURL) in inputFiles.enumerated() {
                autoreleasepool {
                    do {
                        let inputFile = try AVAudioFile(forReading: inputURL)
                        let frameCount = AVAudioFrameCount(inputFile.length)
                        
                        guard frameCount > 0 else {
                            Swift.print("Skipping empty chunk \(index)")
                            return
                        }
                        
                        // Process in smaller buffers to avoid memory spikes
                        let bufferSize: AVAudioFrameCount = min(frameCount, 4096)
                        var remainingFrames = frameCount
                        
                        while remainingFrames > 0 {
                            let framesToRead = min(bufferSize, remainingFrames)
                            guard let buffer = AVAudioPCMBuffer(pcmFormat: processingFormat, frameCapacity: framesToRead) else {
                                Swift.print("Failed to allocate audio buffer for chunk \(index)")
                                break
                            }
                            buffer.frameLength = framesToRead

                            try inputFile.read(into: buffer)
                            try outputFile.write(from: buffer)
                            
                            remainingFrames -= framesToRead
                        }
                        
                        Swift.print("Merged chunk \(index) with \(frameCount) frames")
                        
                        // Delete the chunk file after merging to free disk space
                        try? FileManager.default.removeItem(at: inputURL)
                        
                        // Update progress after each merge for accurate reporting
                        let progress = 0.8 + (Float(index + 1) / Float(inputFiles.count) * 0.2)
                        DispatchQueue.main.async {
                            self.exportProgress = progress
                        }
                    } catch {
                        Swift.print("Error merging chunk \(index): \(error)")
                        // Continue with other chunks
                    }
                }
            }
            
            Swift.print("Final merged file length: \(outputFile.length) frames")
        } catch {
            Swift.print("Error in mergeAudioFilesSync: \(error)")
        }
    }
    
    @MainActor
    private func mergeAudioFiles(_ inputFiles: [URL], outputURL: URL) async throws {
        await Task.detached {
            self.mergeAudioFilesSync(inputFiles, outputURL: outputURL)
        }.value
    }
    
    private func setupCommandCenter() {
        updateNowPlaying()
        // Register ONCE. This runs on every Play, and `addTarget` does not
        // replace a target — it adds another. After ten plays a single tap on
        // the lock screen's pause fired pause ten times.
        guard !remoteCommandsRegistered else { return }
        remoteCommandsRegistered = true

        let commandCenter = MPRemoteCommandCenter.shared()
        commandCenter.playCommand.isEnabled = true
        commandCenter.pauseCommand.isEnabled = true
        commandCenter.playCommand.addTarget { [weak self] (event) -> MPRemoteCommandHandlerStatus in
            self?.resume()
            return .success
        }
        commandCenter.pauseCommand.addTarget { [weak self] (event) -> MPRemoteCommandHandlerStatus in
            self?.pause()
            return .success
        }
        // The lock screen's and Control Center's skip buttons move by chapter,
        // or by passage where there's no chapter to go to.
        commandCenter.nextTrackCommand.addTarget { [weak self] _ in
            self?.skipChapter(forward: true) ?? .commandFailed
        }
        commandCenter.previousTrackCommand.addTarget { [weak self] _ in
            self?.skipChapter(forward: false) ?? .commandFailed
        }
        updateChapterCommands()
    }

    // MARK: - Now Playing & chapters

    private var remoteCommandsRegistered = false

    /// Chapter starts for the document on screen, in reading order. Set by the
    /// reader whenever the document's structure changes; empty for plain text.
    private(set) var chapters: [(title: String, location: Int)] = []

    /// The chapters the lock screen navigates by and names: the same ones the
    /// chapter menu lists, as long as there are at least two. A single chapter
    /// is the document's title, not navigation — "restart the chapter" would
    /// mean "go back to the top" from anywhere.
    ///
    /// This used to apply its own rule (drop the lot when the last chapter
    /// held most of the text), so the lock screen and the chapter menu
    /// disagreed about whether a document had chapters at all. What made that
    /// rule seem necessary — one heading wrapped over four lines arriving as
    /// four chapters — is now fixed where headings are detected.
    nonisolated static func navigable(
        _ chapters: [(title: String, location: Int)]
    ) -> [(title: String, location: Int)] {
        chapters.count >= 2 ? chapters : []
    }

    private var navigableChapters: [(title: String, location: Int)] {
        Self.navigable(chapters)
    }

    func setChapters(_ list: [(title: String, location: Int)]) {
        chapters = list.sorted { $0.location < $1.location }
        updateChapterCommands()
        if remoteCommandsRegistered { updateNowPlaying() }
    }

    /// Always live: without chapters, or past the last one, the buttons move
    /// by passage instead.
    private func updateChapterCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true
    }

    /// Where the read head sits when a unit starts playing.
    ///
    /// Normally its first character. But playback can start partway into a
    /// unit — a chapter usually begins mid-passage — and resetting to the
    /// unit's start there put the head BEFORE the chapter: "next" then found
    /// the same chapter again, and "previous" measured from the wrong place.
    nonisolated static func position(enteringUnit unit: NSRange, from current: Int) -> Int {
        let inside = current >= unit.location && current < unit.location + unit.length
        return inside ? current : unit.location
    }

    /// The first chapter that starts after `position`.
    nonisolated static func nextChapterStart(after position: Int, in starts: [Int]) -> Int? {
        starts.first { $0 > position }
    }

    /// Where "previous" goes, the way a music player does it: well into a
    /// chapter, back to its own start; at the very start of one, to the
    /// chapter before. `grace` is in characters — a couple of seconds of
    /// speech — so a double press walks back through chapters.
    nonisolated static func previousChapterStart(before position: Int, in starts: [Int], grace: Int = 40) -> Int? {
        guard let current = starts.lastIndex(where: { $0 <= position }) else {
            return starts.first
        }
        if position - starts[current] > grace { return starts[current] }
        return current > 0 ? starts[current - 1] : starts[current]
    }

    /// The system voice that would stand in for `studio` right now, if any.
    private func fallbackVoice(for studio: String) -> AVSpeechSynthesisVoice? {
        SystemFallbackVoice.choose(
            forStudio: studio,
            preferred: UserDefaults.standard.string(forKey: SystemFallbackVoice.preferredKey),
            from: usableVoices
        )
    }

    /// Carry on from the passage that couldn't be played, in a system voice.
    ///
    /// Continues this listen only: the Studio voice stays selected, so the next
    /// Play from the app is Studio again.
    private func fallBackToSystemVoice(standingInFor studio: String) -> Bool {
        guard let voice = fallbackVoice(for: studio) else { return false }
        let index = currentSentenceIndex
        activeClipPlayer?.stop()
        isUsingClips = false
        isSpeaking = false
        isPaused = false
        if sentenceRanges.indices.contains(index) {
            playbackPosition = sentenceRanges[index].location
        }
        currentSentenceIndex = index
        studioFallback = (studio: studio, system: voice.name)
        #if STUDIO_TIMING
        StudioTiming.mark("FELL BACK to system voice", "\(voice.name) for \(studio) at unit \(index)")
        #endif
        speak(voice.name)
        return true
    }

    /// Say why the ElevenLabs voice isn't reading, and carry on from the same
    /// passage in a system voice. False when there is none to carry on in.
    @discardableResult
    private func fallBackFromCloudVoice(_ tag: String, reason: String) -> Bool {
        guard let voice = fallbackVoice(for: tag), !CloudVoiceID.isCloud(voice.name) else {
            cloudVoiceProblem = reason
            return false
        }
        let index = currentSentenceIndex
        activeClipPlayer?.stop()
        isUsingClips = false
        isSpeaking = false
        isPaused = false
        if sentenceRanges.indices.contains(index) {
            playbackPosition = sentenceRanges[index].location
        }
        currentSentenceIndex = index
        cloudVoiceProblem = String(localized: "\(reason) Reading in \(voice.name) instead.")
        speak(voice.name)
        return true
    }

    /// Where a skip goes: a chapter when there is a playable one that way,
    /// otherwise a passage, by the same music-player rule.
    ///
    /// Chapters alone left the buttons dead. Heading detection often finds a
    /// few "chapters" in a title block and nothing after, so one Next used them
    /// up and every press after that did nothing; and a chapter whose audio
    /// wasn't available left Previous able only to restart. `playable` says
    /// whether a position can actually be played right now.
    nonisolated static func skipTarget(
        forward: Bool, position: Int, chapters: [Int], passages: [Int],
        playable: (Int) -> Bool
    ) -> Int? {
        let chapter = forward
            ? nextChapterStart(after: position, in: chapters)
            : previousChapterStart(before: position, in: chapters)
        if let chapter, chapter != position, playable(chapter) { return chapter }
        let passage = forward
            ? nextChapterStart(after: position, in: passages)
            : previousChapterStart(before: position, in: passages)
        if let passage, playable(passage) { return passage }
        return nil
    }

    private func skipChapter(forward: Bool) -> MPRemoteCommandHandlerStatus {
        guard let voice = lastUsedVoice else { return .noActionableNowPlayingItem }
        // From the lock screen the app usually can't render, so only somewhere
        // with prepared audio is worth going: jumping to silence stops playback,
        // and once audio stops iOS suspends the app.
        // With a system voice to fall back on, anywhere is playable: an
        // unprepared passage just carries on in that voice.
        let mustBePrepared = isUsingClips && !ForegroundState.shared.isActive
            && fallbackVoice(for: voice) == nil
        let key = PreparedAudioStore.key(speechID: speechId, voice: voice)
        let units = allSentences
        let playable: (Int) -> Bool = { [weak self] position in
            guard mustBePrepared, let self else { return true }
            let unit = self.findSentenceIndex(for: position)
            return units.indices.contains(unit)
                && PreparedAudioStore.hasClip(for: key, text: units[unit])
        }
        guard let target = Self.skipTarget(
            forward: forward,
            position: playbackPosition,
            chapters: navigableChapters.map(\.location),
            passages: sentenceRanges.map(\.location),
            playable: playable
        ) else {
            #if STUDIO_TIMING
            StudioTiming.mark("skip: nowhere playable", "\(forward ? "next" : "previous") from \(playbackPosition)")
            #endif
            return .noSuchContent
        }
        #if STUDIO_TIMING
        StudioTiming.mark(
            "skip", "\(forward ? "next" : "previous") from \(playbackPosition) to \(target) (unit \(findSentenceIndex(for: target)))"
        )
        #endif
        // Restarts playback there when reading, and just moves the position
        // when paused — the same behaviour as tapping in the page.
        setPlaybackPosition(character: target, voice: voice)
        updateNowPlaying()
        return .success
    }

    /// The app icon as cover art, so the lock screen and Control Center show
    /// something other than an empty square. The full-bleed SQUARE icon, not
    /// the round logo: artwork is drawn into a rounded square, and the round
    /// logo's transparent corners came out white.
    private static let artwork: MPMediaItemArtwork? = {
        guard let image = UIImage(named: "NowPlayingArtwork.png") else { return nil }
        return MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }()

    /// What the lock screen names: the chapter being read, or — for a document
    /// without real chapters — the passage being read.
    ///
    /// It used to fall back to the document's first line, which never changes;
    /// with skips moving by passage, every press left the title exactly where
    /// it was. The document's name moves to the album line instead.
    var nowPlayingTitle: String {
        if let chapter = navigableChapters.last(where: { $0.location <= playbackPosition }) {
            return chapter.title
        }
        if allSentences.indices.contains(currentSentenceIndex) {
            let passage = Self.headline(allSentences[currentSentenceIndex])
            if !passage.isEmpty { return passage }
        }
        return documentTitle
    }

    /// The document's name: its only chapter heading when it has exactly one
    /// (usually its title), otherwise its first line.
    var documentTitle: String {
        if chapters.count == 1, let only = chapters.first {
            let title = Self.headline(only.title)
            if !title.isEmpty { return title }
        }
        // Only the opening of the document: splitting a whole book into lines
        // to find its first would be absurd.
        let title = Self.headline(String(speech.prefix(1_000)))
        return title.isEmpty ? "Mi Speaks" : title
    }

    /// A lock-screen-sized name for some text: its first non-empty line, with
    /// runs of whitespace collapsed, cut at a word near 80 characters.
    nonisolated static func headline(_ text: String, limit: Int = 80) -> String {
        let line = text
            .split(whereSeparator: \.isNewline)
            .lazy
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .first { !$0.isEmpty } ?? ""
        guard line.count > limit else { return line }
        let cut = line.prefix(limit)
        let atWord = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return String(atWord) + "…"
    }

    private var lastPublishedTitle: String?

    func updateNowPlaying() {
        let title = nowPlayingTitle
        lastPublishedTitle = title
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: "Mi Speaks",
        ]
        let document = documentTitle
        if document != title { info[MPMediaItemPropertyAlbumTitle] = document }
        if let artwork = Self.artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        #if STUDIO_TIMING
        StudioTiming.mark("now playing", title)
        #endif
    }

    /// Keep the lock screen's title on what is actually being read, as reading
    /// crosses into the next chapter or passage. Cheap when nothing changed.
    private func refreshNowPlayingIfChanged() {
        guard remoteCommandsRegistered else { return }
        if nowPlayingTitle != lastPublishedTitle { updateNowPlaying() }
    }

    internal func pause() {
        if isUsingClips {
            activeClipPlayer?.pause()
            return
        }
        self.isPaused = true
        self.isSpeaking = false
        self.synthesizer.pauseSpeaking(at: .word)
    }
    
    internal func resume() {
        if isUsingClips {
            // After a failure, resuming is a new attempt.
            if let tag = lastUsedVoice, CloudVoiceID.isCloud(tag) { cloudEngine.clearFailure() }
            activeClipPlayer?.resume()
            return
        }
        self.isPaused = false
        self.isSpeaking = true
        self.synthesizer.continueSpeaking()
    }
    
    #if DEBUG
    /// Put the transport into the clip-playing state without a device, so the
    /// seek behaviour can be tested.
    func setClipStateForTesting(usingClips: Bool, speaking: Bool) {
        isUsingClips = usingClips
        isSpeaking = speaking
        currentWordInSentence = NSRange(location: 0, length: 3)
    }
    #endif

    internal func stop() {
        if isUsingClips {
            isUsingClips = false
            isStopping = true
            // Clear the transport state HERE, synchronously. This path used to
            // return without touching isSpeaking/isPaused and leave it to the
            // player's callbacks, so for a window — or for good, if no callback
            // arrived — the app said it was reading while nothing was playing.
            // That is the "stuck in reading but never reads" state, and it also
            // made a seek unreliable: startClipPlayback skips reseating the
            // sentence index while it believes it is still speaking.
            isSpeaking = false
            isPaused = false
            currentWordInSentence = nil
            activeClipPlayer?.stop()
            // Keep the weights loaded: unloading here meant the next Play paid
            // the full load and shader-compile cost again. They are released
            // when the document finishes or the app is put under pressure.
            return
        }
        self.isPaused = false
        self.isSpeaking = false
        self.isStopping = true
        // Kill any deferred sentence-chain hop scheduled before this stop —
        // otherwise stop → quick play within the hop window double-enqueues
        // the next sentence (utterance repeats).
        self.chainToken += 1
        self.synthesizer.stopSpeaking(at: .immediate)
    }
    
    // MARK: - Studio clip playback

    /// Load the model, the lexicons and the phoneme supplement, and compile
    /// the Metal kernels, as soon as a Studio voice is SELECTED.
    ///
    /// Doing this lazily on the first render meant the first sentence paid for
    /// all of it: a 310 MB weight load, a 12 MB lexicon parse, a 2.6 MB
    /// dictionary parse, and the one-time ~4.8s Metal shader compile. That is
    /// the ten-second silence after pressing Play.
    func prepareStudioVoiceIfNeeded(_ voice: String) {
        #if STUDIO_TIMING
        if hasWarmedStudio {
            StudioTiming.mark("warm-up skipped", "already warmed, voice \(voice)")
        } else {
            StudioTiming.mark("warm-up requested", voice)
        }
        #endif
        guard !hasWarmedStudio,
              StudioVoiceSettings.canUse(
                voice: voice,
                hasPremium: EntitlementManager.userDefaults.bool(forKey: "hasPremium")
              )
        else { return }
        hasWarmedStudio = true
        DispatchQueue.main.async { self.isPreparingStudioVoice = true }
        ForegroundState.shared.set(active: true)

        let box = EngineBox(studioEngine)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // Parse the 2.6 MB supplement here too, so the first sentence does
            // not pay for it either.
            var problem: String?
            if let failure = PhonemeSupplement.prepare() {
                engineLog.error("supplement unusable: \(failure.description, privacy: .public)")
                problem = failure.description
            }
            // A bare `try?` here is how a truncated or missing lexicon reached
            // the user as words quietly going missing: the loader threw, nobody
            // looked, and the only symptom was speech with holes in it.
            do {
                _ = try box.engine.warmUp(voice: voice)
            } catch {
                engineLog.error(
                    "Studio engine warm-up failed, speech falls back: \(String(describing: error), privacy: .public)"
                )
                problem = problem ?? String(describing: error)
            }
            let discovered = problem
            Task { @MainActor in
                self?.isPreparingStudioVoice = false
                self?.speechDataProblem = discovered
            }
        }
    }

    private func startClipPlayback(voice: String, fromCharacter: Int? = nil) throws {
        if allSentences.isEmpty {
            parseSentences()
            guard !allSentences.isEmpty else { return }
        }
        if !isSpeaking && !isPaused {
            currentSentenceIndex = findSentenceIndex(for: playbackPosition)
        }
        currentSentenceIndex = min(max(0, currentSentenceIndex), allSentences.count - 1)

        try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try AVAudioSession.sharedInstance().setActive(true)
        setupCommandCenter()

        lastUsedVoice = voice
        isUsingClips = true
        studioAudioRanOut = false
        let isCloud = CloudVoiceID.isCloud(voice)
        let player = isCloud ? cloudClipPlayer : clipPlayer
        if activeClipPlayer !== player { activeClipPlayer?.stop() }
        activeClipPlayer = player
        // Seed the foreground mirror from the real application state: on a
        // cold start no notification has arrived yet, and the engine refuses
        // to render while it believes the app is inactive.
        ForegroundState.shared.set(
            active: UIApplication.shared.applicationState == .active
        )

        #if STUDIO_TIMING
        StudioTiming.mark("clip playback start", "sentence \(currentSentenceIndex) of \(allSentences.count)")
        #endif
        // Convert the absolute position into an offset inside the unit, which
        // is the space the clip's word timings use.
        let withinUnit: Int? = fromCharacter.flatMap { absolute in
            guard currentSentenceIndex < sentenceRanges.count else { return nil }
            let unit = sentenceRanges[currentSentenceIndex]
            let offset = absolute - unit.location
            return (offset > 0 && offset < unit.length) ? offset : nil
        }
        player.start(
            speechID: speechId,
            sentences: allSentences,
            at: currentSentenceIndex,
            voice: voice,
            rate: turbo ? turboConstant : playbackSpeed,
            // Prepared audio is Studio's; ElevenLabs keeps its own.
            preparedKey: isCloud ? nil : PreparedAudioStore.key(
                speechID: speechId, voice: voice, text: speech
            ),
            startingAtCharacter: withinUnit
        )
    }

    /// Map clip playback onto the same published state the live path drives, so
    /// the reader, the widget feed and progress sync need no knowledge of which
    /// engine is speaking.
    private func clipCallbacks() -> ClipPlayer.Callbacks {
        ClipPlayer.Callbacks(
            onSentenceChanged: { [weak self] index in
                guard let self else { return }
                #if STUDIO_TIMING
                StudioTiming.mark("AUDIO sentence started", "\(index)")
                #endif
                if self.sentenceRanges.indices.contains(index) {
                    self.playbackPosition = Self.position(
                        enteringUnit: self.sentenceRanges[index], from: self.playbackPosition
                    )
                }
                self.currentSentenceIndex = index
                self.updateVisibleSentences()
                if let visible = self.visibleSentences.firstIndex(where: {
                    self.sentenceRanges.indices.contains(index)
                        && $0.range.location == self.sentenceRanges[index].location
                }) {
                    self.visibleSentences[visible].isActive = true
                }
            },
            onWordChanged: { [weak self] range in
                guard let self else { return }
                self.currentWordInSentence = range
                // The reader renders the highlight from the ACTIVE sentence's
                // own currentWordRange, not from currentWordInSentence — so
                // setting only the latter left Studio playback with no visible
                // highlight at all.
                if let active = self.visibleSentences.firstIndex(where: { $0.isActive }) {
                    self.visibleSentences[active].currentWordRange = range
                }
                // Per-word position, matching the live path, so the slider and
                // the saved resume point advance inside a sentence rather than
                // jumping a whole sentence at a time.
                if let range, self.sentenceRanges.indices.contains(self.currentSentenceIndex) {
                    let base = self.sentenceRanges[self.currentSentenceIndex].location
                    self.playbackPosition = base + range.location
                    self.playedCount = self.playbackPosition + range.length
                    if self.totalCharacters > 0 {
                        let slider = Float(self.playbackPosition) / Float(self.totalCharacters)
                        if abs(slider - self.sliderPosition) > 0.01 {
                            self.sliderPosition = slider
                        }
                    }
                }
            },
            onStateChanged: { [weak self] playing, paused in
                guard let self else { return }
                self.isSpeaking = playing && !paused
                self.isPaused = paused
            },
            onFinished: { [weak self] in
                guard let self else { return }
                self.isSpeaking = false
                self.isPaused = false
                self.isUsingClips = false
                self.currentWordInSentence = nil
                if let active = self.visibleSentences.firstIndex(where: { $0.isActive }) {
                    self.visibleSentences[active].currentWordRange = nil
                }
            },
            onStalled: { [weak self] in
                guard let self else { return }
                if let tag = self.lastUsedVoice, CloudVoiceID.isCloud(tag) {
                    let reason = self.cloudEngine.lastFailure.map(ElevenLabsSpeechEngine.message(for:))
                        ?? String(localized: "This ElevenLabs voice isn't set up. Check it in the voice list.")
                    if !self.fallBackFromCloudVoice(tag, reason: reason) { self.stop() }
                    return
                }
                // Out of Studio audio and unable to make more. With the screen
                // off, keep listening in a system voice rather than stopping.
                if !ForegroundState.shared.isActive,
                   let studio = self.lastUsedVoice, StudioVoice.isStudioVoice(studio),
                   self.fallBackToSystemVoice(standingInFor: studio) {
                    return
                }
                // Honest failure otherwise: silence with no explanation would
                // be worse than saying so.
                #if STUDIO_TIMING
                StudioTiming.mark("RAN OUT", "buffer idle and cannot make progress")
                #endif
                self.studioAudioRanOut = true
            }
        )
    }

    func highlight(_ currentRange: Range<AttributedString.Index>) {
        clearHighlight()
        self.attributedSpeech?[currentRange].backgroundColor = .accentColor
    }
    
    func clearHighlight() {
        self.attributedSpeech?.backgroundColor = .clear
    }
    
    /// Move the read head to an absolute character offset and, if something was
    /// already playing, carry on from there.
    ///
    /// Used by the page reader's tap-to-jump: the slider gives you a percentage
    /// of a document, which is no way to find a paragraph you can see.
    func setPlaybackPosition(character: Int, voice: String) {
        let wasPlaying = isSpeaking && !isPaused
        // Which path was in use has to be read BEFORE stop(), which clears it.
        let wasUsingClips = isUsingClips
        if isSpeaking || isPaused { stop() }
        playbackPosition = min(max(0, character), totalCharacters)
        sliderPosition = totalCharacters > 0
            ? Float(playbackPosition) / Float(totalCharacters)
            : 0
        currentSentenceIndex = findSentenceIndex(for: playbackPosition)
        updateVisibleSentences()
        guard wasPlaying else { return }

        if wasUsingClips {
            // Start at the word asked for, not at the top of the unit it sits
            // in: a tap in the middle of a unit used to read from the unit's
            // first word, so the highlight landed near the tap and not on it.
            // Restart at once. The 0.15s hop below exists for the synthesizer's
            // didCancel; the clip player has no such delivery to wait out, and
            // hopping made the seek racy — the player's teardown could land
            // between the stop and the restart. Audio still takes a moment to
            // arrive because the target sentence has to be rendered, but that
            // is rendering, not a race.
            try? startClipPlayback(voice: voice, fromCharacter: playbackPosition)
            return
        }
        // stop() is asynchronous through the synthesizer delegate, so starting
        // again in the same turn races it and the old utterance wins.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.speak(voice)
        }
    }

    func setPlaybackPosition(percentage: Float) {
        let newPosition = Int(Float(totalCharacters) * percentage)
        playbackPosition = min(max(0, newPosition), totalCharacters)
        sliderPosition = percentage
        
        // Update the current sentence index based on new position
        currentSentenceIndex = findSentenceIndex(for: playbackPosition)
        updateVisibleSentences()
    }
}

extension String: @retroactive LocalizedError {
    public var errorDescription: String? { return self }
}

extension SpeakEasy: @preconcurrency AVSpeechSynthesizerDelegate {
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        self.isSpeaking = true
        self.isPaused = false

        // Start tracking listening time
        if currentSessionStartTime == nil {
            currentSessionStartTime = Date()
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didPause utterance: AVSpeechUtterance) {
        self.isPaused = true
        self.isSpeaking = false

        // Accumulate listening time when paused
        recordListeningTime()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didContinue utterance: AVSpeechUtterance) {
        self.isSpeaking = true
        self.isPaused = false

        // Restart tracking when continuing
        currentSessionStartTime = Date()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        self.isSpeaking = false
        self.isPaused = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        clearHighlight()

        // Accumulate listening time when cancelled
        recordListeningTime()
    }
    
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        clearHighlight()

        if !self.isStopping {
            // Update playback position to end of current sentence
            if currentSentenceIndex < sentenceRanges.count {
                let range = sentenceRanges[currentSentenceIndex]
                self.playbackPosition = range.location + range.length
            }

            // Move to next sentence
            let nextIndex = currentSentenceIndex + 1

            if nextIndex < allSentences.count {
                // Accumulate listening time before continuing to next sentence
                recordListeningTime()

                // Continue with next sentence
                currentSentenceIndex = nextIndex
                let token = chainToken
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    // Token check: a stop() (and any replay it allowed) that
                    // happened inside this 0.1s hop invalidates the chain, so
                    // the next sentence can't get enqueued twice.
                    if token == self.chainToken && !self.isStopping && self.lastUsedVoice != nil {
                        self.speak(self.lastUsedVoice!)
                    }
                }
                return
            } else {
                // Finished all sentences
                self.playbackPosition = self.totalCharacters
                currentSentenceIndex = max(0, allSentences.count - 1) // Keep at last sentence

                // Accumulate listening time when finishing
                recordListeningTime()
            }
        } else {
            // Accumulate listening time when stopping
            recordListeningTime()
        }

        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        self.isStopping = false
        self.isSpeaking = false
        self.isPaused = false

        DispatchQueue.main.async {
            if self.totalCharacters > 0 {
                self.sliderPosition = Float(self.playbackPosition) / Float(self.totalCharacters)
            }
            self.updateVisibleSentences()
        }
    }

    private func recordListeningTime() {
        #if !targetEnvironment(appExtension)
        guard let startTime = currentSessionStartTime else { return }

        let sessionDuration = Date().timeIntervalSince(startTime)
        currentSessionStartTime = nil

        // Add to cumulative time
        cumulativeListeningTime += sessionDuration

        print("📊 MiSpeaks: Session duration: \(Int(sessionDuration))s, Cumulative: \(Int(cumulativeListeningTime))s")
        #endif
    }
    
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        let newPosition = self.initialPosition + characterRange.location
        let newPlayedCount = newPosition + characterRange.length
        
        // Check if we're on main thread to avoid deadlock
        if Thread.isMainThread {
            // Direct updates when already on main thread
            self.playbackPosition = newPosition
            self.playedCount = newPlayedCount
            
            // Update slider position less frequently
            if self.totalCharacters > 0 {
                let newSliderPosition = Float(self.playbackPosition) / Float(self.totalCharacters)
                if abs(newSliderPosition - self.sliderPosition) > 0.01 {
                    self.sliderPosition = newSliderPosition
                }
            }
            
            // Direct array modification for fastest updates
            self.currentWordInSentence = characterRange
            
            // Find and update active sentence immediately
            if let activeIndex = self.visibleSentences.firstIndex(where: { $0.isActive }) {
                self.visibleSentences[activeIndex].currentWordRange = characterRange
            }
        } else {
            // Use async when on background thread
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                
                self.playbackPosition = newPosition
                self.playedCount = newPlayedCount
                
                // Update slider position less frequently
                if self.totalCharacters > 0 {
                    let newSliderPosition = Float(self.playbackPosition) / Float(self.totalCharacters)
                    if abs(newSliderPosition - self.sliderPosition) > 0.01 {
                        self.sliderPosition = newSliderPosition
                    }
                }
                
                // Direct array modification for fastest updates
                self.currentWordInSentence = characterRange
                
                // Find and update active sentence immediately
                if let activeIndex = self.visibleSentences.firstIndex(where: { $0.isActive }) {
                    self.visibleSentences[activeIndex].currentWordRange = characterRange
                }
            }
        }
    }
}

extension String {
    func split(by length: Int) -> [String] {
        guard self.count > length else { return [self] }
        
        var results = [String]()
        var currentStart = self.startIndex
        
        while currentStart < self.endIndex {
            var chunkEnd = self.index(currentStart, offsetBy: length, limitedBy: self.endIndex) ?? self.endIndex
            
            if chunkEnd < self.endIndex {
                let maxSearchBack = min(100, self.distance(from: currentStart, to: chunkEnd))
                var searchIndex = self.index(chunkEnd, offsetBy: -maxSearchBack, limitedBy: currentStart) ?? currentStart
                var lastGoodBreak = chunkEnd
                
                while searchIndex < chunkEnd {
                    let char = self[searchIndex]
                    if char == " " || char == "\n" || char == "." || char == "!" || char == "?" {
                        lastGoodBreak = self.index(after: searchIndex)
                    }
                    searchIndex = self.index(after: searchIndex)
                }
                
                if lastGoodBreak != chunkEnd && lastGoodBreak > currentStart {
                    chunkEnd = lastGoodBreak
                }
            }
            
            results.append(String(self[currentStart..<chunkEnd]))
            currentStart = chunkEnd
        }
        
        return results
    }
}
