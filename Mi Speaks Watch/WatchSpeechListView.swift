//
//  WatchSpeechListView.swift
//  Mi Speaks Watch
//

import SwiftUI

struct WatchSpeechListView: View {
    @EnvironmentObject private var store: WatchSpeechStore
    /// speechID → Studio voice synced from iPhone.
    @State private var studioVoices: [UUID: String] = [:]

    var body: some View {
        Group {
            if store.speeches.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "waveform")
                        .font(.title2)
                        .foregroundStyle(.tint)
                    Text("No speeches yet")
                        .font(.headline)
                    Text("Save speeches in Mi Speaks on iPhone and they sync here.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding()
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("watch.empty")
            } else {
                List(store.speeches) { speech in
                    NavigationLink(value: speech.id) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.title(for: speech.id))
                                .font(.headline)
                                .lineLimit(2)
                            HStack(spacing: 4) {
                                Text("\(speech.playbackPercentage)% read")
                                    .foregroundStyle(.secondary)
                                if let voice = studioVoices[speech.id] {
                                    Label(voice, systemImage: "waveform")
                                        .foregroundStyle(.tint)
                                        .lineLimit(1)
                                        .accessibilityLabel(Text("Studio Voice · \(voice)"))
                                }
                            }
                            .font(.caption2)
                        }
                    }
                    .accessibilityIdentifier("watch.row.\(speech.id.uuidString)")
                    .swipeActions {
                        if studioVoices[speech.id] != nil {
                            Button(role: .destructive) {
                                studioVoices[speech.id] = nil
                                WatchStudioReceiver.shared.removeLocally(speech.id)
                            } label: {
                                Label("Remove Studio Audio", systemImage: "waveform.slash")
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Mi Speaks")
        .navigationDestination(for: UUID.self) { id in
            WatchPlayerView(speechID: id)
        }
        .onAppear {
            store.refresh()
        }
        .task { await loadStudioVoices() }
        .onReceive(NotificationCenter.default.publisher(for: .studioPacksDidChange)) { _ in
            Task { await loadStudioVoices() }
        }
        .onChange(of: store.speeches.map(\.id), initial: true) { _, ids in
            // Studio audio for speeches deleted on iPhone.
            WatchStudioReceiver.shared.keepOnly(Set(ids))
        }
        .task {
            await store.prefetchTitles()
        }
    }

    private func loadStudioVoices() async {
        guard !WatchScreenshotMode.isActive else { return }
        studioVoices = await Task.detached(priority: .utility) {
            StudioPackLibrary.shared.details().mapValues { $0.voiceName }
        }.value
    }
}
