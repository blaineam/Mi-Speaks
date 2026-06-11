//
//  MiSpeaksShortcuts.swift
//  Mi Speaks
//
//  App Shortcuts surfaced in Spotlight and Siri with zero setup.
//

import AppIntents

struct MiSpeaksShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: PlaySpeechIntent(),
            phrases: [
                "Play \(.applicationName)",
                "Resume reading in \(.applicationName)",
                "Start reading with \(.applicationName)",
            ],
            shortTitle: "Play",
            systemImageName: "play.fill"
        )
        AppShortcut(
            intent: ImportContentIntent(),
            phrases: [
                "Import into \(.applicationName)",
                "Add text to \(.applicationName)",
                "Save this to \(.applicationName)",
            ],
            shortTitle: "Import",
            systemImageName: "square.and.arrow.down"
        )
    }
}
