//
//  SpeechesManager.swift
//  Mi Speaks
//
//  Created by blaine on 7/28/23.
//

import SwiftUI

@MainActor
class SpeechesManager: ObservableObject {
    /// Shared instance so App Intents and Spotlight indexing operate on the
    /// same in-memory list that the UI observes.
    static let shared: SpeechesManager = {
        #if DEBUG
        if UITestMode.isActive { return SpeechesManager(store: UITestMode.keyValueStore) }
        #endif
        return SpeechesManager()
    }()

    // Safe initialization — no force-cast of iCloud data
    var speeches: [Speech] = []

    @Published var selectedSpeach: Int? = nil
    /// Guards accessed only on main queue
    private var isRestoring = false
    private var hasRestored = false

    /// Where the library list syncs (iCloud KVS). Injectable so tests can
    /// play "another device" without depending on the simulator's iCloud.
    private let store: KeyValueSyncing

    init(store: KeyValueSyncing = NSUbiquitousKeyValueStore.default) {
        self.store = store
        store.synchronize()
        UserDefaults.standard.synchronize()
        if let data = store.data(forKey: "Mi-Speaks-Speeches") {
            do {
                self.speeches = try PropertyListDecoder().decode([Speech].self, from: data)
            } catch {
                Swift.print(error)
                self.speeches = []
            }
        } else if let data = UserDefaults.standard.data(forKey: "Mi-Speaks-Speeches") {
            do {
                self.speeches = try PropertyListDecoder().decode([Speech].self, from: data)
                store.set(data, forKey: "Mi-Speaks-Speeches")
                self.store.synchronize()
            } catch {
                Swift.print(error)
                self.speeches = []
            }
        } else {
            self.speeches = []
        }

        self.applySyncedProgress()
        self.restore()

        // iCloud posts this on its own background queue
        // (com.apple.kvs.client.callback). It used to arrive at a
        // main-actor-isolated selector, and Swift 6 checks isolation at
        // runtime: every library change pushed from iCloud crashed the app.
        // Delivered on the main queue instead, the same as the watch does.
        NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyCloudChange() }
        }

        // Heal the Spotlight index on launch so existing libraries are searchable.
        let speeches = self.speeches
        DispatchQueue.global(qos: .utility).async {
            SpeechIndexer.shared.reindexAll(speeches: speeches) { id in
                ADadta.shared.string("Mi-Speaks-Speech-" + id.uuidString)
            }
        }
    }

    /// Overlay newer cross-device progress (phone/watch LWW store) onto the
    /// decoded speech list.
    private func applySyncedProgress() {
        for index in speeches.indices {
            if let synced = ProgressSyncStore.shared.progress(for: speeches[index].id),
               synced.position != speeches[index].playbackPosition {
                speeches[index].playbackPosition = synced.position
            }
        }
    }

    func restore() {
        // All guard checks on main queue to prevent TOCTOU races
        guard !isRestoring else {
            Swift.print("Restore already in progress, skipping")
            return
        }

        guard !hasRestored else {
            Swift.print("Restore already completed, skipping")
            return
        }

        isRestoring = true

        // Capture the current known IDs on main queue before going to background
        let knownIDs = Set(self.speeches.map { $0.id })

        Task.detached {
            var newSpeeches: [(UUID, Int)] = []

            ADadta.shared.getAll()?.forEach({ (key: String, value: [Any]?) in
                guard key.hasPrefix("Mi-Speaks-Speech-") && key.hasSuffix(".plist") else {
                    return
                }

                guard let string = value else {
                    Swift.print("could not parse value for key: \(key)")
                    return
                }

                let speechKey = key.replacingOccurrences(of: "Mi-Speaks-Speech-", with: "")
                                   .replacingOccurrences(of: ".plist", with: "")

                guard let uuid = UUID(uuidString: speechKey) else {
                    Swift.print("could not parse speech uuid from: \(speechKey)")
                    return
                }

                if knownIDs.contains(uuid) {
                    return
                }

                let length = (string.first as? String)?.count ?? 0
                newSpeeches.append((uuid, length))
            })

            // Dispatch all mutations to main queue in a single batch
            if !newSpeeches.isEmpty {
                DispatchQueue.main.async {
                    var didAdd = false
                    for (uuid, length) in newSpeeches {
                        guard !self.speeches.contains(where: { $0.id == uuid }) else {
                            continue
                        }
                        let speech = Speech(id: uuid, length: length)
                        self.speeches.append(speech)
                        didAdd = true
                    }
                    if didAdd {
                        self.sync()
                    }
                    self.isRestoring = false
                    self.hasRestored = true
                    self.mirrorLibraryToCloud()
                }
            } else {
                DispatchQueue.main.async {
                    self.isRestoring = false
                    self.hasRestored = true
                    self.mirrorLibraryToCloud()
                }
            }
        }
    }

    /// Bulk-upsert every speech body into the CloudKit watch mirror that
    /// isn't already mirrored at its current content (hash-diffed and batched
    /// inside SpeechCloudStore). Runs after launch restore and on external
    /// library change, so the watch can cold-load any speech — including ones
    /// saved before the mirror existed — without opening them on iPhone first.
    func mirrorLibraryToCloud() {
        guard SpeechCloudStore.shared.isEnabled else { return }
        let speeches = self.speeches
        DispatchQueue.global(qos: .utility).async {
            let texts: [(id: UUID, text: String)] = speeches.compactMap { speech in
                guard let text = ADadta.shared.string("Mi-Speaks-Speech-" + speech.id.uuidString),
                      !text.isEmpty else { return nil }
                return (speech.id, text)
            }
            Task { @MainActor in SpeechCloudStore.shared.mirrorAll(texts: texts) }
        }
    }

    /// Take in a library change made on another device.
    internal func applyCloudChange() {
        if let data = store.data(forKey: "Mi-Speaks-Speeches") {
            do {
                self.speeches = try PropertyListDecoder().decode([Speech].self, from: data)
            } catch {
                Swift.print(error)
            }
        }
        ProgressSyncStore.shared.mergeExternalChanges()
        self.applySyncedProgress()
        self.objectWillChange.send()
        // Library changed externally — top up the watch's CloudKit mirror
        // (no-op when every body is already mirrored at its current hash).
        self.mirrorLibraryToCloud()
    }

    func sync() {

        DispatchQueue.main.async {
            if let data = try? PropertyListEncoder().encode(self.speeches) {
                self.store.set(data, forKey: "Mi-Speaks-Speeches")
                self.store.synchronize()
                self.objectWillChange.send()
            }
            self.store.synchronize()
        }
    }

    func add(speech: String) -> Speech {
        let newSpeech = Speech(length: speech.count)
        ADadta.shared.store(speech, forKey: "Mi-Speaks-Speech-" + newSpeech.id.uuidString)
        self.speeches.append(newSpeech)
        self.sync()
        SpeechIndexer.shared.indexSpeech(id: newSpeech.id, text: speech)
        SpeechCloudStore.shared.upsert(id: newSpeech.id, text: speech)
        return newSpeech
    }

    func remove(at: Int) {
        let id = self.speeches[at].id
        ADadta.shared.remove("Mi-Speaks-Speech-" + id.uuidString)
        self.speeches.remove(at: at)
        self.sync()
        SpeechIndexer.shared.removeSpeech(id: id)
        SpeechCloudStore.shared.delete(id: id)
        ProgressSyncStore.shared.remove(id: id)
    }

    func remove(id: UUID) {
        ADadta.shared.remove("Mi-Speaks-Speech-" + id.uuidString)
        self.speeches.removeAll { speech in
            return speech.id == id
        }
        self.sync()
        SpeechIndexer.shared.removeSpeech(id: id)
        SpeechCloudStore.shared.delete(id: id)
        ProgressSyncStore.shared.remove(id: id)
    }

    func update(at: Int, speech: String) {
        let id = self.speeches[at].id
        ADadta.shared.store(speech, forKey: "Mi-Speaks-Speech-" + id.uuidString)
        self.speeches[at].length = speech.count
        self.sync()
        SpeechIndexer.shared.indexSpeech(id: id, text: speech)
        SpeechCloudStore.shared.upsert(id: id, text: speech)
    }

    func update(at: Int, playbackPosition: Int) {
        self.speeches[at].playbackPosition = playbackPosition
        ProgressSyncStore.shared.record(id: self.speeches[at].id, position: playbackPosition)
        self.sync()
    }

    func update(id: UUID, speech: String) {
        if let index = self.find(id: id) {
            self.update(at: index, speech: speech)
        } else {
            _ = self.add(speech: speech)
        }
        self.sync()
    }

    func update(id: UUID, playbackPosition: Int) {
        if let index = self.find(id: id) {
            self.update(at: index, playbackPosition: playbackPosition)
        }
        self.sync()
    }

    func get(at: Int) -> Speech {
        return self.speeches[at]
    }

    func find(id: UUID) -> Int? {
        return self.speeches.firstIndex { storedSpeech in
            return storedSpeech.id == id
        }
    }

    func getSpeech(id: UUID) -> Speech? {
        return self.speeches.first { storedSpeech in
            return storedSpeech.id == id
        }
    }
}
