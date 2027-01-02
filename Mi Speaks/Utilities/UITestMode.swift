//
//  UITestMode.swift
//  Mi Speaks
//
//  A deterministic launch mode for the XCUITest suites. DEBUG builds only:
//  the mode, and every call into it, is inside `#if DEBUG`, so a Release build
//  compiles none of it and no launch argument can reach it. (The one thing
//  Release does compile, `uiTestValue`, returns its view untouched there.)
//
//  Launching with `-UITestMode` makes the app hermetic:
//    - the library, its reading positions and the premium flag live in a
//      throwaway UserDefaults suite ("MiSpeaksUITest") instead of iCloud KVS
//      and the App Group, and speech text, imported PDFs, prepared audio and
//      the Studio model directory live under a temp folder;
//    - nothing reaches the network or an account: no CloudKit mirror, no
//      StoreKit enumeration, no Watch session, no Spotlight indexing, no
//      review prompt, and the Personal Voice permission prompt is never shown;
//    - speech is muted, so playback is silent but still drives the real
//      synthesizer callbacks the reader animates from;
//    - animations are off.
//
//  Options, all optional:
//    -UITestFixture empty|default|full|book   the library to seed (default: default)
//    -UITestPremium                           grant Premium
//    -UITestStudio                            keep the simulator's Studio stand-in
//                                             (StudioVoiceStub); off otherwise, so
//                                             the system-voice path is the default
//    -UITestVoiceBanner 1|0                   force the better-voices banner state
//    -UITestVoice <name>|studio               preselect a voice
//    -UITestOpenSpeech <uuid>                 open that speech in the reader
//    -UITestKeepState                         keep the previous launch's state
//                                             (for relaunch/persistence tests)
//
//  The App Store screenshot flow (`ScreenshotMode`) is separate and unchanged;
//  the two can be combined.
//

#if DEBUG
import Foundation
import PDFKit
import UIKit

enum UITestMode {

    static let launchArgument = "-UITestMode"

    /// Read once; tests substitute their own.
    nonisolated(unsafe) static var arguments: [String] = ProcessInfo.processInfo.arguments

    static var isActive: Bool { arguments.contains(launchArgument) }

    private static func value(after flag: String) -> String? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else {
            return nil
        }
        return arguments[index + 1]
    }

    // MARK: - Options

    enum Fixture: String, CaseIterable {
        case empty, `default`, full, book
    }

    static var fixture: Fixture {
        value(after: "-UITestFixture").flatMap(Fixture.init(rawValue:)) ?? .default
    }

    static var grantsPremium: Bool { isActive && arguments.contains("-UITestPremium") }

    /// `-UITestNoPrices`: the App Store answers the plans screen with nothing.
    static var pricesUnreachable: Bool { isActive && arguments.contains("-UITestNoPrices") }
    static var keepsState: Bool { arguments.contains("-UITestKeepState") }

    /// Whether the simulator Studio stand-in stays on. Off by default in test
    /// mode: with it on, every Studio voice reads as installed and the
    /// better-voices banner can never appear.
    static var usesStudioStub: Bool { arguments.contains("-UITestStudio") }

    /// A forced answer for "does this device need a better voice?", which
    /// otherwise depends on the voices the simulator happens to have.
    static var forcedVoiceBanner: Bool? {
        guard isActive, let raw = value(after: "-UITestVoiceBanner") else { return nil }
        return raw == "1" || raw.lowercased() == "true"
    }

    /// The voice to preselect. "studio" means the default Studio voice.
    static var voice: String? {
        guard isActive, let raw = value(after: "-UITestVoice") else { return nil }
        return raw == "studio" ? StudioVoice.default : raw
    }

    static var openSpeechID: UUID? {
        guard isActive else { return nil }
        return value(after: "-UITestOpenSpeech").flatMap(UUID.init(uuidString:))
    }

    // MARK: - Isolated storage

    static let defaultsSuiteName = "MiSpeaksUITest"

    /// Stands in for the App Group suite (premium flag, widget snapshot, share
    /// queue) and backs the in-memory iCloud KVS.
    nonisolated(unsafe) static let defaults: UserDefaults = UserDefaults(suiteName: defaultsSuiteName)!

    static var storageRoot: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("MiSpeaksUITest", isDirectory: true)
    }

    static var documentsDirectory: URL { storageRoot.appendingPathComponent("Documents", isDirectory: true) }
    static var pdfDirectory: URL { storageRoot.appendingPathComponent("ImportedPDFs", isDirectory: true) }
    static var preparedAudioDirectory: URL { storageRoot.appendingPathComponent("PreparedAudio", isDirectory: true) }
    static var studioVoicesDirectory: URL { storageRoot.appendingPathComponent("StudioVoices", isDirectory: true) }

    /// The iCloud KVS stand-in, persisted in `defaults` so `-UITestKeepState`
    /// relaunches see what the previous launch saved.
    static let keyValueStore = DefaultsKeyValueStore(defaults: defaults)

    /// Standard-defaults keys the reader persists across launches; cleared so
    /// one test's voice, speed or dismissed banner can't leak into the next.
    @MainActor static var resetStandardKeys: [String] { [
        SpeakEasy.selectedVoiceDefaultsKey,
        SpeakEasy.playbackSpeedDefaultsKey,
        SpeakEasy.showAllLanguagesDefaultsKey,
        SystemFallbackVoice.preferredKey,
        "MiSpeaks.didDismissVoiceQualityBanner",
        SpeechCloudStore.mirrorStateDefaultsKey,
        MiSpeaksSuite.lastKnownKey,   // a run staged as a Suite member must not carry into the next
    ] }

    // MARK: - Fixtures

    static let welcomeID = UUID(uuidString: "11111111-0000-0000-0000-000000000001")!
    static let articleID = UUID(uuidString: "11111111-0000-0000-0000-000000000002")!
    static let notesID = UUID(uuidString: "11111111-0000-0000-0000-000000000003")!
    /// The demo book, under the screenshot flow's id so both modes agree.
    static var bookID: UUID { ScreenshotMode.demoSpeechID }

    static let welcomeText = """
        Welcome to Mi Speaks. This is the first sentence. Here is the second one. \
        Listening is easier than reading. Press play to begin. That is the end.
        """

    static var articleText: String {
        var sentences = ["Long Article."]
        for number in 2...40 {
            sentences.append("This is sentence number \(number) of the long article.")
        }
        return sentences.joined(separator: " ")
    }

    static let notesText = "Shopping Notes. Buy bread and milk. Call the library about the late book."

    struct FixtureSpeech: Equatable {
        let id: UUID
        let text: String
        /// Fraction already read.
        let progress: Double

        /// Rounded up, so "half read" shows as 50% rather than 49%.
        var position: Int { Int((Double(text.count) * progress).rounded(.up)) }

        var speech: Speech {
            Speech(id: id, length: text.count, playbackPosition: position)
        }
    }

    /// The library each fixture seeds, in order.
    static func speeches(for fixture: Fixture) -> [FixtureSpeech] {
        let welcome = FixtureSpeech(id: welcomeID, text: welcomeText, progress: 0)
        let article = FixtureSpeech(id: articleID, text: articleText, progress: 0.5)
        let notes = FixtureSpeech(id: notesID, text: notesText, progress: 0)
        switch fixture {
        case .empty: return []
        case .default: return [welcome, article]
        case .full: return [welcome, article, notes]
        case .book: return [welcome, article]
        }
    }

    // MARK: - Launch

    /// First thing in `MiSpeaksApp.init`, before any singleton reads storage.
    @MainActor
    static func bootstrap() {
        guard isActive else { return }
        let manager = FileManager.default
        if !keepsState {
            try? manager.removeItem(at: storageRoot)
            defaults.removePersistentDomain(forName: defaultsSuiteName)
            for key in resetStandardKeys { UserDefaults.standard.removeObject(forKey: key) }
        }
        for directory in [documentsDirectory, pdfDirectory, preparedAudioDirectory] {
            try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        SpeechCloudStore.shared.isEnabled = false
        LastReadStore.defaultsOverride = defaults
        UIView.setAnimationsEnabled(false)

        if grantsPremium { defaults.set(true, forKey: "hasPremium") }
        if let voice { UserDefaults.standard.set(voice, forKey: SpeakEasy.selectedVoiceDefaultsKey) }

        if !keepsState { seed(fixture) }
    }

    /// Write a fixture's library where the (redirected) singletons read it.
    @MainActor
    static func seed(_ fixture: Fixture) {
        var library = speeches(for: fixture)
        for item in library {
            ADadta.shared.store(item.text, forKey: "Mi-Speaks-Speech-" + item.id.uuidString)
        }
        if fixture == .book, let book = stageBook() {
            library.append(book)
        }
        if fixture != .empty {
            // Prepared Studio audio for the welcome speech, so the library's
            // status line and the storage screen have something to show.
            stagePreparedAudio(for: speeches(for: .default)[0])
        }
        let encoded = try? PropertyListEncoder().encode(library.map(\.speech))
        keyValueStore.set(encoded, forKey: "Mi-Speaks-Speeches")
    }

    /// The screenshot flow's demo book, saved as a library speech with its PDF.
    @MainActor
    static func stageBook() -> FixtureSpeech? {
        guard let staged = ScreenshotMode.stageBook() else { return nil }
        ADadta.shared.store(staged.text, forKey: "Mi-Speaks-Speech-" + bookID.uuidString)
        return FixtureSpeech(id: bookID, text: staged.text, progress: 0)
    }

    /// A complete preparation in the default Studio voice. The clips are a few
    /// stub bytes each: enough for sizes and "prepared" status, never played.
    static func stagePreparedAudio(for item: FixtureSpeech) {
        let voice = StudioVoice.default
        let key = PreparedAudioStore.key(speechID: item.id, voice: voice)
        let units = SentenceParser.parse(item.text).map(\.text)
        var entries: [PreparedAudioStore.Manifest.Entry] = []
        try? PreparedAudioStore.prepare(key)
        for (index, unit) in units.enumerated() {
            let url = PreparedAudioStore.clipURL(for: key, text: unit)
            try? Data(repeating: 0, count: 4_096).write(to: url)
            entries.append(.init(
                index: index, duration: 1, words: [], text: unit, file: url.lastPathComponent
            ))
        }
        try? PreparedAudioStore.save(
            .init(textHash: PreparedAudioStore.hash(item.text), voice: voice, entries: entries),
            for: key
        )
    }
}

/// `KeyValueSyncing` over a UserDefaults suite: the iCloud KVS stand-in.
final class DefaultsKeyValueStore: KeyValueSyncing, @unchecked Sendable {
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func data(forKey aKey: String) -> Data? {
        defaults.data(forKey: aKey)
    }

    func set(_ aData: Data?, forKey aKey: String) {
        defaults.set(aData, forKey: aKey)
    }

    @discardableResult
    func synchronize() -> Bool { true }
}
#endif

import SwiftUI

extension View {
    /// A machine-readable state ("playing", "selected"…) for the UI tests to
    /// assert on. Applied only in a DEBUG build running `-UITestMode`; in every
    /// other build and launch the view is returned untouched, so VoiceOver
    /// never hears these English test values.
    @ViewBuilder
    func uiTestValue(_ value: @autoclosure () -> String) -> some View {
        #if DEBUG
        if UITestMode.isActive {
            accessibilityValue(Text(verbatim: value()))
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// No animations under `-UITestMode`, so the UI tests never wait on (or
    /// race) a transition. Untouched in every other build and launch.
    @ViewBuilder
    func uiTestDisablesAnimations() -> some View {
        #if DEBUG
        if UITestMode.isActive {
            transaction { $0.disablesAnimations = true }
                // The dark screens: a simulator did not always take the appearance the test runner set.
                .preferredColorScheme(UITestMode.arguments.contains("-UITestDark") ? .dark : nil)
        } else {
            self
        }
        #else
        self
        #endif
    }
}
