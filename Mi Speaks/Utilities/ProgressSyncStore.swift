//
//  ProgressSyncStore.swift
//  Mi Speaks
//
//  Cross-device playback-progress sync (speech id + character offset +
//  timestamp) over NSUbiquitousKeyValueStore with last-writer-wins merging.
//  Shared between the iOS app and the watchOS app so phone and watch can
//  resume each other's reading position.
//

import Foundation

struct PlaybackProgress: Codable, Equatable {
    /// Character offset into the speech text.
    var position: Int
    /// Seconds since 1970 of the device-local write. Last writer wins.
    var updatedAt: TimeInterval
}

/// Abstraction over `NSUbiquitousKeyValueStore` so tests never touch iCloud.
protocol KeyValueSyncing: AnyObject {
    func data(forKey aKey: String) -> Data?
    func set(_ aData: Data?, forKey aKey: String)
    @discardableResult func synchronize() -> Bool
}

extension NSUbiquitousKeyValueStore: KeyValueSyncing {}

@MainActor
final class ProgressSyncStore {
    static let shared: ProgressSyncStore = {
        #if DEBUG && os(iOS)
        if UITestMode.isActive { return ProgressSyncStore(store: UITestMode.keyValueStore) }
        #endif
        return ProgressSyncStore()
    }()
    static let kvsKey = "Mi-Speaks-Progress"

    private let store: KeyValueSyncing
    private(set) var progress: [String: PlaybackProgress] = [:]

    init(store: KeyValueSyncing = NSUbiquitousKeyValueStore.default) {
        self.store = store
        self.progress = Self.decode(store.data(forKey: Self.kvsKey)) ?? [:]
    }

    // MARK: - Codec

    static func decode(_ data: Data?) -> [String: PlaybackProgress]? {
        guard let data else { return nil }
        return try? PropertyListDecoder().decode([String: PlaybackProgress].self, from: data)
    }

    static func encode(_ value: [String: PlaybackProgress]) -> Data? {
        return try? PropertyListEncoder().encode(value)
    }

    // MARK: - Merge

    /// Pure last-writer-wins merge: for every speech id, the entry with the
    /// newest `updatedAt` survives. Ties prefer the local value (stable).
    static func merge(
        local: [String: PlaybackProgress],
        remote: [String: PlaybackProgress]
    ) -> [String: PlaybackProgress] {
        var merged = local
        for (key, remoteEntry) in remote {
            if let localEntry = merged[key] {
                if remoteEntry.updatedAt > localEntry.updatedAt {
                    merged[key] = remoteEntry
                }
            } else {
                merged[key] = remoteEntry
            }
        }
        return merged
    }

    // MARK: - API

    func progress(for id: UUID) -> PlaybackProgress? {
        return progress[id.uuidString]
    }

    /// Record a local position update and push it to iCloud KVS.
    func record(id: UUID, position: Int, at date: Date = Date()) {
        let entry = PlaybackProgress(position: position, updatedAt: date.timeIntervalSince1970)
        // Never go backwards in time for the same id (e.g. clock-skewed write
        // already merged from the other device with a newer stamp and a
        // different position is preserved only if it is genuinely newer).
        if let existing = progress[id.uuidString], existing.updatedAt > entry.updatedAt {
            return
        }
        progress[id.uuidString] = entry
        push()
    }

    func remove(id: UUID) {
        progress.removeValue(forKey: id.uuidString)
        push()
    }

    /// Merge externally-changed KVS data into the local view (LWW) and write
    /// the merged result back so both devices converge.
    func mergeExternalChanges() {
        let remote = Self.decode(store.data(forKey: Self.kvsKey)) ?? [:]
        let merged = Self.merge(local: progress, remote: remote)
        if merged != progress || merged != remote {
            progress = merged
            push()
        }
    }

    private func push() {
        if let data = Self.encode(progress) {
            store.set(data, forKey: Self.kvsKey)
            store.synchronize()
        }
    }
}
