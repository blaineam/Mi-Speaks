//
//  SpeechesManager.swift
//  Mi Speaks
//
//  Created by blaine on 7/28/23.
//

import SwiftUI

struct Speech: Codable, Identifiable {
    var id = UUID()
    var length: Int = 0
    var playbackPosition: Int = 0
    var playbackPercentage: Int {
        guard length > 0 else {
            return 0
        }
        return Int(
            (
                Double(
                    self.playbackPosition
                )
                /
                Double(
                    length
                )
            )
            *
            100
        )
    }
}

class SpeechesManager: ObservableObject {
    // Safe initialization — no force-cast of iCloud data
    var speeches: [Speech] = []

    @Published var selectedSpeach: Int? = nil
    /// Guards accessed only on main queue
    private var isRestoring = false
    private var hasRestored = false

    init() {
        NSUbiquitousKeyValueStore.default.synchronize()
        UserDefaults.standard.synchronize()
        if let data = NSUbiquitousKeyValueStore.default.data(forKey: "Mi-Speaks-Speeches") {
            do {
                self.speeches = try PropertyListDecoder().decode([Speech].self, from: data)
            } catch {
                Swift.print(error)
                self.speeches = []
            }
        } else if let data = UserDefaults.standard.data(forKey: "Mi-Speaks-Speeches") {
            do {
                self.speeches = try PropertyListDecoder().decode([Speech].self, from: data)
                NSUbiquitousKeyValueStore.default.set(data, forKey: "Mi-Speaks-Speeches")
                NSUbiquitousKeyValueStore.default.synchronize()
            } catch {
                Swift.print(error)
                self.speeches = []
            }
        } else {
            self.speeches = []
        }

        self.restore()

        NotificationCenter.default.addObserver(self, selector: #selector(notificationFromCloud(notification:)), name: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: nil)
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
                }
            } else {
                DispatchQueue.main.async {
                    self.isRestoring = false
                    self.hasRestored = true
                }
            }
        }
    }

    @objc internal func notificationFromCloud(notification: NSNotification) {
        if let data = NSUbiquitousKeyValueStore.default.data(forKey: "Mi-Speaks-Speeches") {
            do {
                self.speeches = try PropertyListDecoder().decode([Speech].self, from: data)
            } catch {
                Swift.print(error)
            }
        }
        self.objectWillChange.send()
    }

    func sync() {

        DispatchQueue.main.async {
            if let data = try? PropertyListEncoder().encode(self.speeches) {
                NSUbiquitousKeyValueStore.default.set(data, forKey: "Mi-Speaks-Speeches")
                NSUbiquitousKeyValueStore.default.synchronize()
                self.objectWillChange.send()
            }
            NSUbiquitousKeyValueStore.default.synchronize()
        }
    }

    func add(speech: String) -> Speech {
        let newSpeech = Speech(length: speech.count)
        ADadta.shared.store(speech, forKey: "Mi-Speaks-Speech-" + newSpeech.id.uuidString)
        self.speeches.append(newSpeech)
        self.sync()
        return newSpeech
    }

    func remove(at: Int) {
        ADadta.shared.remove("Mi-Speaks-Speech-" + self.speeches[at].id.uuidString)
        self.speeches.remove(at: at)
        self.sync()
    }

    func remove(id: UUID) {
        ADadta.shared.remove("Mi-Speaks-Speech-" + id.uuidString)
        self.speeches.removeAll { speech in
            return speech.id == id
        }
        self.sync()
    }

    func update(at: Int, speech: String) {
        ADadta.shared.store(speech, forKey: "Mi-Speaks-Speech-" + self.speeches[at].id.uuidString)
        self.speeches[at].length = speech.count
        self.sync()
    }

    func update(at: Int, playbackPosition: Int) {
        self.speeches[at].playbackPosition = playbackPosition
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
