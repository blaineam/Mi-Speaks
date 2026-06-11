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
    private var observer: NSObjectProtocol?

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
                self?.refresh()
            }
        }

        refresh()
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - List + progress

    /// Decode the speech list from KVS and overlay the freshest progress.
    func refresh() {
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
