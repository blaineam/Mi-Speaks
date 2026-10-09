//
//  WatchPlayerView.swift
//  Mi Speaks Watch
//
//  Reader animation: the current sentence fills the screen with the word
//  being spoken highlighted live (willSpeakRangeOfSpeechString); neighboring
//  sentences are dimmed for context and auto-scroll keeps the current one
//  centered. The digital crown scrubs through sentences with haptic detents;
//  skip back/forward and play/pause live in the bottom toolbar, and a
//  settings sheet picks the voice and playback speed.
//

import AVFoundation
import SwiftUI

struct WatchPlayerView: View {
    @EnvironmentObject private var store: WatchSpeechStore
    @StateObject private var player = WatchPlayerModel()

    let speechID: UUID

    @State private var loadState: LoadState = .loading
    @State private var crownIndex: Double = 0
    @State private var isShowingSettings = false
    @State private var scrubCommit: DispatchWorkItem?

    @AppStorage("MiSpeaks.Watch.VoiceIdentifier") private var voiceIdentifier: String = ""
    @AppStorage("MiSpeaks.Watch.PlaybackSpeed") private var playbackSpeed: Double = 1.0

    enum LoadState: Equatable {
        case loading
        case ready
        case unavailable
    }

    var body: some View {
        Group {
            switch loadState {
            case .loading:
                ProgressView("Loading…")
            case .unavailable:
                VStack(spacing: 8) {
                    Image(systemName: "icloud.slash")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    Text("Not downloaded yet")
                        .font(.headline)
                    Text("Open Mi Speaks on iPhone while online to sync this speech.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding()
            case .ready:
                playerBody
            }
        }
        .navigationTitle(store.title(for: speechID))
        .task {
            await loadText()
        }
        .onChange(of: voiceIdentifier) { _, newValue in
            // Applies IMMEDIATELY: mid-speech the current sentence restarts
            // in the new voice.
            player.applyVoice(identifier: newValue)
        }
        .onReceive(NotificationCenter.default.publisher(for: .studioPacksDidChange)) { _ in
            player.refreshStudio()
        }
        .onChange(of: playbackSpeed) { _, newValue in
            player.applySpeed(multiplier: Float(newValue))
        }
        .onDisappear {
            scrubCommit?.cancel()
            if player.isSpeaking || player.isPaused {
                player.stop()
            }
        }
    }

    // MARK: - Reader

    private var playerBody: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let error = player.playbackError {
                        Label(error, systemImage: "speaker.slash")
                            .font(.caption2)
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let studioVoice = player.studioVoiceName {
                        Label("Studio Voice · \(studioVoice)", systemImage: "waveform")
                            .font(.caption2)
                            .foregroundStyle(.tint)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let notice = player.voiceNotice {
                        Label(notice, systemImage: "person.wave.2")
                            .font(.caption2)
                            .foregroundStyle(.yellow)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(visibleIndices, id: \.self) { index in
                        sentenceView(at: index)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(index)
                    }
                    // SELF-DIAGNOSING status line (always on, Release too): the
                    // ACTUAL output route + render/session/playing facts of the
                    // last playback attempt, so the user can read the real route
                    // off the watch and report it. Route shown first.
                    if let diagnostic = player.diagnostic {
                        Text(diagnostic.summary)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(diagnostic.route == "Speaker" ? .green : .orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 4)
                            .accessibilityLabel("Audio status: \(diagnostic.summary)")
                    }
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 32) // keep the last line clear of the bottom bar
            }
            .onChange(of: player.currentSentenceIndex) { _, newIndex in
                crownIndex = Double(newIndex)
                withAnimation(.easeInOut(duration: 0.3)) {
                    proxy.scrollTo(newIndex, anchor: .center)
                }
            }
        }
        .focusable()
        .digitalCrownRotation(
            $crownIndex,
            from: 0,
            through: Double(max(player.sentences.count - 1, 0)),
            by: 1,
            sensitivity: .medium,
            isContinuous: false,
            isHapticFeedbackEnabled: true
        )
        .onChange(of: crownIndex) { _, newValue in
            let target = Int(newValue.rounded())
            guard target != player.currentSentenceIndex else { return }
            player.scrub(to: target)
            scheduleScrubCommit()
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isShowingSettings = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .accessibilityLabel("Playback settings")
                .accessibilityIdentifier("watch.player.settings")
            }
            ToolbarItemGroup(placement: .bottomBar) {
                Button {
                    player.skipBackward()
                } label: {
                    Image(systemName: "backward.fill")
                }
                .accessibilityLabel("Previous sentence")
                .accessibilityIdentifier("watch.player.back")

                Button {
                    if player.isSpeaking {
                        player.pause()
                    } else {
                        player.play()
                    }
                } label: {
                    Image(systemName: player.isSpeaking ? "pause.fill" : "play.fill")
                        .font(.title3)
                }
                .buttonStyle(.borderedProminent)
                .clipShape(Circle())
                .accessibilityLabel(player.isSpeaking ? "Pause" : "Play")
                .accessibilityIdentifier("watch.player.playPause")
                .watchUITestValue(player.isPaused ? "paused" : (player.isSpeaking ? "playing" : "stopped"))

                Button {
                    player.skipForward()
                } label: {
                    Image(systemName: "forward.fill")
                }
                .accessibilityLabel("Next sentence")
                .accessibilityIdentifier("watch.player.forward")
            }
        }
        .sheet(isPresented: $isShowingSettings) {
            WatchPlaybackSettingsView(
                voiceIdentifier: $voiceIdentifier,
                playbackSpeed: $playbackSpeed,
                progressPercentage: player.progressPercentage
            )
        }
    }

    /// Debounce speech restart so crown detents don't re-speak every click;
    /// playback resumes at the landing sentence once the crown settles.
    private func scheduleScrubCommit() {
        scrubCommit?.cancel()
        let work = DispatchWorkItem { player.commitScrub() }
        scrubCommit = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    /// Current sentence ± a small context window.
    private var visibleIndices: [Int] {
        let count = player.sentences.count
        guard count > 0 else { return [] }
        let center = min(max(player.currentSentenceIndex, 0), count - 1)
        let start = max(0, center - 1)
        let end = min(count, center + 3)
        return Array(start..<end)
    }

    @ViewBuilder
    private func sentenceView(at index: Int) -> some View {
        let sentence = player.sentences[index]
        let isCurrent = index == player.currentSentenceIndex
        if isCurrent, let wordRange = player.currentWordRange {
            Text(highlighted(sentence.text, wordRange: wordRange))
                .font(.body)
                .accessibilityIdentifier("watch.player.sentence")
        } else if isCurrent {
            Text(sentence.text)
                .font(.body)
                .foregroundStyle(.primary)
                .accessibilityIdentifier("watch.player.sentence")
        } else {
            Text(sentence.text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .opacity(0.6)
        }
    }

    /// Word-level highlight inside the current sentence.
    private func highlighted(_ text: String, wordRange: NSRange) -> AttributedString {
        var attributed = AttributedString(text)
        if wordRange.location >= 0, wordRange.location + wordRange.length <= text.count {
            let start = attributed.index(attributed.startIndex, offsetByCharacters: wordRange.location)
            let end = attributed.index(start, offsetByCharacters: wordRange.length)
            attributed[start..<end].backgroundColor = .accentColor.opacity(0.4)
        }
        return attributed
    }

    private func loadText() async {
        guard let text = try? await store.text(for: speechID), !text.isEmpty else {
            if loadState == .loading {
                loadState = (store.cachedText(for: speechID) == nil) ? .unavailable : .ready
            }
            return
        }
        let position = store.speeches.first(where: { $0.id == speechID })?.playbackPosition ?? 0
        // Studio audio synced from iPhone, where it has the passage.
        if !WatchScreenshotMode.isActive { player.studioLibrary = .shared }
        player.load(speechID: speechID, text: text, position: position)
        player.onProgress = { id, position in
            store.recordProgress(id: id, position: position)
        }
        player.nowPlayingTitle = store.title(for: speechID)
        player.preferredVoiceIdentifier = voiceIdentifier.isEmpty ? nil : voiceIdentifier
        player.playbackSpeedMultiplier = Float(playbackSpeed)
        crownIndex = Double(player.currentSentenceIndex)
        loadState = .ready
        // App Store screenshot: stage the reader animation mid-word, silently.
        // Primed a beat after .ready so the ScrollView exists and its
        // onChange(currentSentenceIndex) auto-scroll centers the sentence.
        let qaAutoPlay = ProcessInfo.processInfo.arguments.contains("-MiSpeaksQAAutoPlay")
        if WatchScreenshotMode.scene == "player", !qaAutoPlay {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                // Localized: primeForScreenshot falls back to "first 8
                // characters" when the word is absent, which in German put the
                // highlight across "Wähle ei" — a mid-word box that reads as a
                // rendering bug in a store screenshot. Each translation names a
                // word that actually occurs in its own sentence 2.
                player.primeForScreenshot(
                    sentenceIndex: 2,
                    highlighting: String(
                        localized: "lifelike",
                        comment: "Watch screenshot: word highlighted mid-read. MUST appear verbatim in sentence 2 of the first demo speech for this language."
                    )
                )
            }
        }
        #if DEBUG
        // QA hook (simulator runtime evidence): -MiSpeaksQAAutoPlay starts
        // real playback on open so logs capture the live audio route.
        if qaAutoPlay {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                player.play()
            }
        }
        #endif
    }
}

// MARK: - Voice + speed settings

struct WatchPlaybackSettingsView: View {
    @Binding var voiceIdentifier: String
    @Binding var playbackSpeed: Double
    let progressPercentage: Int

    @Environment(\.dismiss) private var dismiss
    @AppStorage("MiSpeaks.Watch.ShowAllLanguages") private var showAllLanguages = false

    private static let speedOptions: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]

    private var selectedVoiceName: String {
        guard !voiceIdentifier.isEmpty,
              let voice = AVSpeechSynthesisVoice(identifier: voiceIdentifier) else {
            return "Default"
        }
        return voice.name
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        WatchVoiceListView(
                            voiceIdentifier: $voiceIdentifier,
                            showAllLanguages: $showAllLanguages
                        )
                    } label: {
                        HStack {
                            Text("Voice")
                            Spacer()
                            Text(selectedVoiceName)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .accessibilityIdentifier("watch.settings.voice")
                    Picker("Speed", selection: $playbackSpeed) {
                        ForEach(Self.speedOptions, id: \.self) { speed in
                            Text(speed == 1.0 ? "1×" : String(format: "%g×", speed)).tag(speed)
                        }
                    }
                    .accessibilityIdentifier("watch.settings.speed")
                } footer: {
                    Text("\(progressPercentage)% read. Changes apply immediately.")
                        .accessibilityIdentifier("watch.settings.progress")
                }
            }
            .navigationTitle("Playback")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("watch.settings.done")
                }
            }
        }
    }
}

/// Voice list with per-voice preview, filtered to the user's language unless
/// "All Languages" is on. Personal voices are listed only when this watch is
/// actually authorized to speak with them (watchOS reports Personal Voice as
/// unsupported, so in practice they are excluded here — never show a voice
/// that can't speak).
struct WatchVoiceListView: View {
    @Binding var voiceIdentifier: String
    @Binding var showAllLanguages: Bool

    @Environment(\.dismiss) private var dismiss
    @StateObject private var previewer = VoicePreviewer()
    @State private var personalVoicesAllowed = VoiceCatalog.personalVoicesAuthorized

    private var voices: [AVSpeechSynthesisVoice] {
        VoiceCatalog.displayVoices(
            from: AVSpeechSynthesisVoice.speechVoices(),
            localeIdentifier: VoiceCatalog.preferredLanguageIdentifier(),
            showAllLanguages: showAllLanguages,
            personalVoicesAllowed: personalVoicesAllowed
        )
    }

    var body: some View {
        List {
            Toggle("All Languages", isOn: $showAllLanguages)
                .accessibilityIdentifier("watch.voices.allLanguages")

            voiceRow(id: "default", name: "Default", language: nil, isSelected: voiceIdentifier.isEmpty) {
                voiceIdentifier = ""
            } preview: {
                previewer.preview(name: "the default voice", voice: nil)
            }

            ForEach(voices, id: \.identifier) { voice in
                voiceRow(
                    id: voice.identifier,
                    name: voice.name,
                    language: showAllLanguages ? voice.language : nil,
                    isSelected: voiceIdentifier == voice.identifier
                ) {
                    voiceIdentifier = voice.identifier
                } preview: {
                    previewer.preview(voice: voice)
                }
            }
        }
        .navigationTitle("Voice")
        .onAppear {
            // UI tests never raise the permission prompt.
            if WatchScreenshotMode.isUITest { return }
            // Personal Voice authorization is per device; ask here so any
            // device that does support it lists personal voices correctly.
            AVSpeechSynthesizer.requestPersonalVoiceAuthorization { status in
                DispatchQueue.main.async {
                    personalVoicesAllowed = (status == .authorized)
                }
            }
        }
        .onDisappear {
            previewer.stop()
        }
    }

    @ViewBuilder
    private func voiceRow(
        id: String,
        name: String,
        language: String?,
        isSelected: Bool,
        select: @escaping () -> Void,
        preview: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 6) {
            Button(action: select) {
                HStack {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(name).lineLimit(1)
                        if let language {
                            Text(language)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if isSelected {
                        Image(systemName: "checkmark")
                            .foregroundStyle(.green)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("watch.voice.\(id)")
            .watchUITestValue(isSelected ? "selected" : "")
            Button(action: preview) {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.caption)
            }
            .buttonStyle(.bordered)
            .clipShape(Circle())
            .accessibilityLabel("Preview \(name)")
        }
    }
}

extension View {
    /// A machine-readable state for the watch UI tests; applied only in a
    /// DEBUG build running `-UITestMode`, so VoiceOver never hears it.
    @ViewBuilder
    func watchUITestValue(_ value: @autoclosure () -> String) -> some View {
        if WatchScreenshotMode.isUITest {
            accessibilityValue(Text(verbatim: value()))
        } else {
            self
        }
    }
}
