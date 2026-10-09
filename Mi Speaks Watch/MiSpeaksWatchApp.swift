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

    init() {
        // UI tests start from the default voice, speed and language filter,
        // not whatever the previous test chose (DEBUG + -UITestMode only).
        if WatchScreenshotMode.isUITest {
            for key in WatchScreenshotMode.uiTestResetKeys {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        // Receives Studio audio prepared on iPhone.
        if !WatchScreenshotMode.isActive { WatchStudioReceiver.shared.activate() }
    }

    /// App Store screenshot scene "player" deep-links straight onto the demo
    /// speech's player (`WatchScreenshotMode`); empty in normal runs.
    @State private var path: [UUID] =
        WatchScreenshotMode.scene == "player" ? [WatchScreenshotMode.playerSpeechID] : []

    var body: some Scene {
        WindowGroup {
            NavigationStack(path: $path) {
                WatchSpeechListView()
            }
            .environmentObject(store)
        }
    }
}
