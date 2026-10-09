//
//  WatchSpeechStore.swift
//  Mi Speaks Watch
//
//  Read-only library for the watch:
//  - speech list + playback positions from iCloud key-value storage (the
//    same "Mi-Speaks-Speeches" KVS payload the phone writes)
//  - newest progress overlaid from the LWW ProgressSyncStore
//  - speech text bodies fetched from the CloudKit private-database mirror
//    (watchOS cannot access the iCloud Drive ubiquity container) and cached
//    locally so previously-opened speeches work offline
//
//  Compiled into the iOS app target too so its logic is unit-testable.
//

import Combine
import Foundation

/// Gated App Store screenshot flow for the watch app, mirroring the phone's
/// `-MiSpeaksScreenshotMode` (SpeakEasy.init): launching with
///   -MiSpeaksScreenshotScene <list|player>
/// loads fictional demo speeches instead of the user's synced library. The
/// demo text is written straight into the local text cache, so no iCloud KVS
/// payload, CloudKit fetch, or progress sync is involved — and `refresh()`
/// is pinned so external KVS changes can't replace the demo list mid-capture.
enum WatchScreenshotMode {
    static var isActive: Bool { scene != nil || isUITest }

    /// The watch's XCUITest launch mode (`-UITestMode`), DEBUG builds only:
    /// the same pinned demo library with no iCloud KVS, CloudKit or Watch
    /// session, plus `-UITestFixture empty` for the empty state. Release
    /// builds compile it as a constant false.
    static var isUITest: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-UITestMode")
        #else
        return false
        #endif
    }

    /// The player settings a UI-test launch clears (see MiSpeaksWatchApp).
    static let uiTestResetKeys = [
        "MiSpeaks.Watch.VoiceIdentifier", "MiSpeaks.Watch.PlaybackSpeed", "MiSpeaks.Watch.ShowAllLanguages",
    ]

    /// `-UITestFixture empty` in UI-test mode: no speeches at all.
    static var isEmptyFixture: Bool {
        guard isUITest else { return false }
        let args = ProcessInfo.processInfo.arguments
        guard let flag = args.firstIndex(of: "-UITestFixture"), args.indices.contains(flag + 1) else {
            return false
        }
        return args[flag + 1] == "empty"
    }

    /// The requested scene ("list" / "player"), if any.
    static var scene: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let flag = args.firstIndex(of: "-MiSpeaksScreenshotScene"),
              args.indices.contains(flag + 1) else { return nil }
        return args[flag + 1]
    }

    /// The speech the "player" scene opens mid-read.
    static let playerSpeechID = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000001")!

    /// Fictional demo library: (id, text, fraction already read). The first
    /// line doubles as the derived title, so keep it short.
    ///
    /// Localized, like the iPhone's `ScreenshotMode.sampleCopy`: these are the
    /// only words on the watch's screenshot scenes. The chrome around them is
    /// two icons and a percentage, so an English demo library made a German or
    /// Japanese capture look untranslated no matter what the app did.
    static var demoSpeeches: [(id: UUID, text: String, progress: Double)] {
        [
            (playerSpeechID,
             String(localized: """
                Listen Anywhere.
                Mi Speaks reads anything aloud, right from your wrist. \
                Choose a voice you love and watch the words light up as lifelike speech follows along. \
                Long reads sync from your iPhone, and your place is saved across every device. \
                Press play on a walk, on the commute, or while dinner simmers.
                """),
             0.10),
            (UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000002")!,
             String(localized: """
                The Art of Slow Mornings.
                There is a quiet kind of magic in the hour before the day begins. \
                A kettle hums, light moves across the table, and nothing needs you yet.
                """),
             0.62),
            (UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000003")!,
             String(localized: """
                Field Notes from the Trail.
                The ridge opened up just past the third switchback, and the whole valley appeared at once. \
                We stopped counting miles and started counting hawks.
                """),
             0.07)
        ]
    }
}

@MainActor
final class WatchSpeechStore: ObservableObject {

    @Published private(set) var speeches: [Speech] = []
    @Published private(set) var titles: [String: String] = [:]

    static let speechesKVSKey = "Mi-Speaks-Speeches"
    static let titlesDefaultsKey = "MiSpeaks.WatchTitles"

    private let kvs: KeyValueSyncing
    private let progressStore: ProgressSyncStore
    private let cloud: SpeechCloudStore
    private let defaults: UserDefaults
    private let cacheDirectory: URL
    nonisolated(unsafe) private var observer: NSObjectProtocol?

    init(
        kvs: KeyValueSyncing = NSUbiquitousKeyValueStore.default,
        progressStore: ProgressSyncStore = .shared,
        cloud: SpeechCloudStore = .shared,
        defaults: UserDefaults = .standard,
        cacheDirectory: URL? = nil,
        observeCloudChanges: Bool = true
    ) {
        self.kvs = kvs
        self.progressStore = progressStore
        self.cloud = cloud
        self.defaults = defaults
        self.cacheDirectory = cacheDirectory
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("SpeechTexts", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.cacheDirectory, withIntermediateDirectories: true)
        self.titles = (defaults.dictionary(forKey: Self.titlesDefaultsKey) as? [String: String]) ?? [:]

        if observeCloudChanges {
            observer = NotificationCenter.default.addObserver(
                forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }

        if WatchScreenshotMode.isActive {
            seedScreenshotDemo()
        } else {
            refresh()
        }
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - List + progress

    /// Decode the speech list from KVS and overlay the freshest progress.
    func refresh() {
        guard !WatchScreenshotMode.isActive else { return }   // demo list is pinned
        kvs.synchronize()
        var list: [Speech] = []
        if let data = kvs.data(forKey: Self.speechesKVSKey) {
            list = (try? PropertyListDecoder().decode([Speech].self, from: data)) ?? []
        }
        progressStore.mergeExternalChanges()
        for index in list.indices {
            if let synced = progressStore.progress(for: list[index].id) {
                list[index].playbackPosition = synced.position
            }
        }
        let updated = list
        if Thread.isMainThread {
            self.speeches = updated
        } else {
            DispatchQueue.main.async {
                self.speeches = updated
            }
        }
    }

    /// Build the fictional demo library for App Store screenshots: titles in
    /// memory, text bodies in the local cache (so the player's normal
    /// cached-text path serves them with no CloudKit/KVS traffic).
    private func seedScreenshotDemo() {
        var list: [Speech] = []
        for demo in WatchScreenshotMode.isEmptyFixture ? [] : WatchScreenshotMode.demoSpeeches {
            try? demo.text.write(to: cacheURL(for: demo.id), atomically: true, encoding: .utf8)
            titles[demo.id.uuidString] = Self.deriveTitle(from: demo.text)
            var speech = Speech()
            speech.id = demo.id
            speech.length = demo.text.count
            speech.playbackPosition = Int(Double(demo.text.count) * demo.progress)
            list.append(speech)
        }
        speeches = list
    }

    /// Record progress made on the watch (LWW; phone picks it up via KVS).
    func recordProgress(id: UUID, position: Int) {
        progressStore.record(id: id, position: position)
        if let index = speeches.firstIndex(where: { $0.id == id }) {
            speeches[index].playbackPosition = position
        }
    }

    // MARK: - Titles

    func title(for id: UUID) -> String {
        return titles[id.uuidString] ?? "Speech"
    }

    private func cacheTitle(_ title: String, for id: UUID) {
        titles[id.uuidString] = title
        defaults.set(titles, forKey: Self.titlesDefaultsKey)
    }

    // MARK: - Text bodies (CloudKit mirror + local cache)

    private func cacheURL(for id: UUID) -> URL {
        return cacheDirectory.appendingPathComponent("\(id.uuidString).txt")
    }

    func cachedText(for id: UUID) -> String? {
        return try? String(contentsOf: cacheURL(for: id), encoding: .utf8)
    }

    /// Cached text if available, otherwise fetched from CloudKit and cached.
    func text(for id: UUID) async throws -> String? {
        if let cached = cachedText(for: id) {
            return cached
        }
        guard let fetched = try await cloud.fetchText(id: id) else {
            return nil
        }
        try? fetched.write(to: cacheURL(for: id), atomically: true, encoding: .utf8)
        await MainActor.run {
            self.cacheTitle(Self.deriveTitle(from: fetched), for: id)
        }
        return fetched
    }

    /// Prefetch titles for list rows that don't have one yet.
    func prefetchTitles() async {
        for speech in speeches where titles[speech.id.uuidString] == nil {
            if let cached = cachedText(for: speech.id) {
                await MainActor.run {
                    self.cacheTitle(Self.deriveTitle(from: cached), for: speech.id)
                }
            } else if let fetched = try? await cloud.fetchText(id: speech.id) {
                try? fetched.write(to: cacheURL(for: speech.id), atomically: true, encoding: .utf8)
                await MainActor.run {
                    self.cacheTitle(Self.deriveTitle(from: fetched), for: speech.id)
                }
            }
        }
    }

    /// First line, capped — same shape as the phone's Spotlight titles.
    static func deriveTitle(from text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Empty Speech" }
        let firstLine = trimmed.components(separatedBy: .newlines).first ?? trimmed
        return String(firstLine.prefix(60))
    }
}
