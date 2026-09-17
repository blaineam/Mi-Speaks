//
//  WatchSpeechListView.swift
//  Mi Speaks Watch
//

import SwiftUI

struct WatchSpeechListView: View {
    @EnvironmentObject private var store: WatchSpeechStore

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
            } else {
                List(store.speeches) { speech in
                    NavigationLink(value: speech.id) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.title(for: speech.id))
                                .font(.headline)
                                .lineLimit(2)
                            Text("\(speech.playbackPercentage)% read")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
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
        .onChange(of: store.speeches.map(\.id), initial: true) { _, ids in
            // Studio audio for speeches deleted on iPhone.
            WatchStudioReceiver.shared.keepOnly(Set(ids))
        }
        .task {
            await store.prefetchTitles()
        }
    }
}
