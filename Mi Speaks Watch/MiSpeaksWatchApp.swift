//
//  MiSpeaksWatchApp.swift
//  Mi Speaks Watch
//
//  Standalone on-watch TTS player. Read-only: speeches are created and
//  edited on iPhone/iPad; the watch lists, plays, and syncs progress.
//

import SwiftUI

@main
struct MiSpeaksWatchApp: App {
    @StateObject private var store = WatchSpeechStore()

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                WatchSpeechListView()
            }
            .environmentObject(store)
        }
    }
}
