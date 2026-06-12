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
            player.preferredVoiceIdentifier = newValue.isEmpty ? nil : newValue
        }
        .onChange(of: playbackSpeed) { _, newValue in
            player.playbackSpeedMultiplier = Float(newValue)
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
                    ForEach(visibleIndices, id: \.self) { index in
                        sentenceView(at: index)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(index)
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
            }
            ToolbarItemGroup(placement: .bottomBar) {
                Button {
                    player.skipBackward()
                } label: {
                    Image(systemName: "backward.fill")
                }
                .accessibilityLabel("Previous sentence")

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

                Button {
                    player.skipForward()
                } label: {
                    Image(systemName: "forward.fill")
                }
                .accessibilityLabel("Next sentence")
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
        } else if isCurrent {
            Text(sentence.text)
                .font(.body)
                .foregroundStyle(.primary)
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
        if WatchScreenshotMode.scene == "player" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                player.primeForScreenshot(sentenceIndex: 2, highlighting: "lifelike")
            }
        }
    }
}

// MARK: - Voice + speed settings

struct WatchPlaybackSettingsView: View {
    @Binding var voiceIdentifier: String
    @Binding var playbackSpeed: Double
    let progressPercentage: Int

    @Environment(\.dismiss) private var dismiss

    private static let speedOptions: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]

    /// Installed voices for the user's language first, then the rest.
    private var voices: [AVSpeechSynthesisVoice] {
        let language = AVSpeechSynthesisVoice.currentLanguageCode()
        let prefix = String(language.prefix(2))
        return AVSpeechSynthesisVoice.speechVoices().sorted {
            let lhsLocal = $0.language.hasPrefix(prefix)
            let rhsLocal = $1.language.hasPrefix(prefix)
            if lhsLocal != rhsLocal { return lhsLocal }
            return $0.name < $1.name
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Voice", selection: $voiceIdentifier) {
                        Text("Default").tag("")
                        ForEach(voices, id: \.identifier) { voice in
                            Text(voice.name).tag(voice.identifier)
                        }
                    }
                    Picker("Speed", selection: $playbackSpeed) {
                        ForEach(Self.speedOptions, id: \.self) { speed in
                            Text(speed == 1.0 ? "1×" : String(format: "%g×", speed)).tag(speed)
                        }
                    }
                } footer: {
                    Text("\(progressPercentage)% read. Changes apply from the next sentence.")
                }
            }
            .navigationTitle("Playback")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
