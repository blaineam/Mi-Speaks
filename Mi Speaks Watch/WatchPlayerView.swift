//
//  WatchPlayerView.swift
//  Mi Speaks Watch
//
//  Reader animation: the current sentence is shown prominently with the
//  word being spoken highlighted live (willSpeakRangeOfSpeechString);
//  neighboring sentences are dimmed for context.
//

import SwiftUI

struct WatchPlayerView: View {
    @EnvironmentObject private var store: WatchSpeechStore
    @StateObject private var player = WatchPlayerModel()

    let speechID: UUID

    @State private var loadState: LoadState = .loading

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
        .onDisappear {
            if player.isSpeaking || player.isPaused {
                player.stop()
            }
        }
    }

    private var playerBody: some View {
        VStack(spacing: 6) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(visibleIndices, id: \.self) { index in
                            sentenceView(at: index)
                                .id(index)
                        }
                    }
                }
                .onChange(of: player.currentSentenceIndex) { _, newIndex in
                    withAnimation(.easeInOut(duration: 0.3)) {
                        proxy.scrollTo(newIndex, anchor: .center)
                    }
                }
            }

            Gauge(value: Double(player.progressPercentage), in: 0...100) {
                EmptyView()
            }
            .gaugeStyle(.accessoryLinearCapacity)
            .tint(.accentColor)

            HStack {
                Text("\(player.progressPercentage)%")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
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
            }
        }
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
        } else {
            Text(sentence.text)
                .font(.body)
                .foregroundStyle(isCurrent ? .primary : .secondary)
                .opacity(isCurrent ? 1.0 : 0.5)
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
