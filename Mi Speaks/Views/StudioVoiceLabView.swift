//
//  StudioVoiceLabView.swift
//  Mi Speaks
//
//  A developer screen for hearing Studio Voices inside the real app, before
//  they are wired into the reader.
//
//  It drives the SHIPPING pieces — `KokoroSpeechEngine` through
//  `RenderAheadBuffer`, playback from the rendered files, and the word
//  highlight replayed against the player clock — rather than a shortcut, so
//  what you hear here is what the reader will do. That makes it an integration
//  test you can listen to.
//
//  DEBUG only. It is reachable from Help, and compiled out of release builds.
//

#if DEBUG
import AVFoundation
import SwiftUI

@MainActor
final class StudioVoiceLab: ObservableObject {

    @Published var voice = StudioVoice.default
    @Published var sentenceIndex = 0
    @Published var highlighted: NSRange?
    @Published var status = ""
    @Published var isPlaying = false
    @Published var bufferedSeconds: TimeInterval = 0

    /// Public domain, and its proper nouns are exactly what Kokoro drops
    /// without the CMUdict supplement — so if "Bennet" and "Darcy" are
    /// audible, the whole OOV path is working.
    let sentences = [
        "It is a truth universally acknowledged, that a single man in possession of a good fortune, must be in want of a wife.",
        "Mr. Bennet was among the earliest of those who waited on Mr. Bingley.",
        "Elizabeth had never been more astonished than when Darcy followed them to Netherfield.",
    ]

    private let engineBox = EngineBox(StudioEngine.make())
    private var engine: SpeechEngine { engineBox.engine }
    private lazy var buffer: RenderAheadBuffer = {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("studio-lab", isDirectory: true)
        return RenderAheadBuffer(
            engine: engine,
            directory: directory,
            configuration: .init(lookaheadSeconds: 60, maxClipsAhead: 4, retainBehind: 1)
        )
    }()
    private var player: AVAudioPlayer?
    private var ticker: Timer?
    private let speechID = UUID()

    var currentText: String { sentences[min(sentenceIndex, sentences.count - 1)] }

    func start() {
        guard StudioEngine.isAvailable else {
            status = "Studio Voices need a real device — MLX cannot create a Metal device in the simulator."
            return
        }
        guard StudioVoiceStore.isModelInstalled else {
            status = "Install the voice model first."
            return
        }
        // The engine only renders while the app is active, and the mirror may
        // not have seen a notification yet on a cold start.
        ForegroundState.shared.set(active: true)

        status = "warming up…"
        Task.detached(priority: .userInitiated) { [engineBox] in
            let elapsed = try? engineBox.engine.warmUp()
            await MainActor.run {
                self.status = elapsed.map {
                    String(format: "warm-up %.2fs — rendering…", $0)
                } ?? "warm-up failed"
                self.beginBuffering()
            }
        }
    }

    private func beginBuffering() {
        sentenceIndex = 0
        buffer.onClipReady = { [weak self] clip in
            Task { @MainActor in
                guard let self else { return }
                self.bufferedSeconds = self.buffer.bufferedSeconds
                if !self.isPlaying, clip.sentenceIndex == self.sentenceIndex {
                    self.playCurrent()
                }
            }
        }
        buffer.begin(
            .init(speechID: speechID, sentences: sentences, voice: voice, rate: 1.0),
            startingAt: 0
        )
    }

    private func playCurrent() {
        guard let clip = buffer.clip(at: sentenceIndex) else {
            status = "rendering sentence \(sentenceIndex + 1)…"
            return
        }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
            let player = try AVAudioPlayer(contentsOf: clip.url)
            #if DEBUG
            if UITestMode.isActive { player.volume = 0 }   // silent UI tests
            #endif
            player.prepareToPlay()
            self.player = player
            isPlaying = true
            status = "speaking \(sentenceIndex + 1) of \(sentences.count)"
            player.play()
            ticker = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick(clip) }
            }
        } catch {
            status = "playback failed: \(error.localizedDescription)"
        }
    }

    private func tick(_ clip: RenderedClip) {
        guard let player else { return }
        if !player.isPlaying {
            advance()
            return
        }
        highlighted = clip.word(at: player.currentTime)?.range
    }

    private func advance() {
        ticker?.invalidate(); ticker = nil
        player = nil
        highlighted = nil
        isPlaying = false
        sentenceIndex += 1
        guard sentenceIndex < sentences.count else {
            sentenceIndex = sentences.count - 1
            status = "done"
            return
        }
        buffer.advance(to: sentenceIndex)
        bufferedSeconds = buffer.bufferedSeconds
        playCurrent()
    }

    /// Render the website's voice samples on this device. See
    /// `WebsiteSampleRenderer` — the page's claim that the clips are made by
    /// the shipping engine is only true if they are made here.
    func renderWebsiteSamples() {
        guard StudioEngine.isAvailable, StudioVoiceStore.isModelInstalled else {
            status = "install the model first"
            return
        }
        ForegroundState.shared.set(active: true)
        status = "rendering website samples…"
        Task.detached(priority: .userInitiated) { [engineBox] in
            WebsiteSampleRenderer.renderAll(engine: engineBox.engine) { line in
                Task { @MainActor in self.status = line }
            }
        }
    }

    func stop() {
        ticker?.invalidate(); ticker = nil
        player?.stop(); player = nil
        isPlaying = false
        highlighted = nil
        buffer.stop()
        engine.unload()
        status = "stopped"
    }
}

struct StudioVoiceLabView: View {
    @StateObject private var lab = StudioVoiceLab()
    @StateObject private var installer = StudioVoiceInstaller()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                installSection

                if StudioVoiceStore.isModelInstalled {
                    readerSection
                    voiceSection
                    Button("Render website samples") { lab.renderWebsiteSamples() }
                        .font(.caption)
                }

                if !lab.status.isEmpty {
                    Text(lab.status)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(20)
        }
        .navigationTitle("Studio Voices")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { lab.stop() }
    }

    @ViewBuilder
    private var installSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch installer.phase {
            case .installed:
                Label(
                    "Model installed (\(StudioVoiceInstaller.formatted(bytes: StudioVoiceStore.installedBytes)))",
                    systemImage: "checkmark.circle.fill"
                )
                .foregroundStyle(.green)
                Button("Remove", role: .destructive) { installer.removeAll() }
                    .font(.caption)
            case let .downloading(completed, total):
                ProgressView(value: installer.phase.fraction)
                Text(
                    total > 0
                        ? "\(StudioVoiceInstaller.formatted(bytes: completed)) of \(StudioVoiceInstaller.formatted(bytes: total))"
                        : "starting…"
                )
                .font(.caption.monospaced())
                Button("Cancel") { installer.cancel() }.font(.caption)
            case .verifying:
                ProgressView()
                Text("verifying…").font(.caption)
            case .notInstalled:
                Text("Studio Voices need a one-time download of \(StudioVoiceInstaller.approximateDownloadDescription). Wi-Fi recommended.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Download voice model") { installer.install() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("lab.install")
            case let .failed(message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                Button("Try again") { installer.install() }
            }
            if !KokoroSpeechEngine.isSupported {
                Text("This is the simulator — MLX cannot create a Metal device here, so the system synthesizer is standing in for the neural one. The buffer, timings and playback are real; only the voice is not.")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("lab.simulatorNote")
            }
        }
    }

    @ViewBuilder
    private var readerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(highlightedText)
                .font(.system(size: 24, weight: .regular, design: .serif))
                .lineSpacing(6)
            HStack {
                Button(lab.isPlaying ? "Stop" : "Play") {
                    lab.isPlaying ? lab.stop() : lab.start()
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("lab.playStop")
                Spacer()
                Text(String(format: "buffered %.0fs", lab.bufferedSeconds))
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var voiceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Voice").font(.headline)
            LazyVGrid(columns: [.init(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                ForEach(StudioVoice.all) { candidate in
                    Button {
                        lab.stop()
                        lab.voice = candidate.id
                        if installer.installedVoices.contains(candidate.id) {
                            lab.start()
                        } else {
                            installer.installVoicePack(candidate.id)
                        }
                    } label: {
                        VStack(spacing: 2) {
                            Text(candidate.displayName).font(.caption.weight(.semibold))
                            Text(candidate.accent == .british ? "UK" : "US")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 10)
                                .fill(candidate.id == lab.voice
                                      ? Color.accentColor.opacity(0.25)
                                      : Color.secondary.opacity(0.10))
                        )
                        .overlay(alignment: .topTrailing) {
                            if !installer.installedVoices.contains(candidate.id) {
                                Image(systemName: "arrow.down.circle")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .padding(4)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// The spoken word on a filled accent background, matching the reader.
    private var highlightedText: AttributedString {
        let text = lab.currentText
        var result = AttributedString(text)
        guard let range = lab.highlighted,
              let swiftRange = Range(range, in: text),
              let lower = AttributedString.Index(swiftRange.lowerBound, within: result),
              let upper = AttributedString.Index(swiftRange.upperBound, within: result)
        else { return result }
        result[lower..<upper].backgroundColor = .accentColor
        result[lower..<upper].foregroundColor = .white
        return result
    }
}
#endif
