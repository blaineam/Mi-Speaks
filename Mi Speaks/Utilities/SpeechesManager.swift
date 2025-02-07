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
    var speeches: [Speech] = (NSUbiquitousKeyValueStore.default.array(forKey: "Mi-Speaks-Speeches") ?? []) as! [Speech]
    
    @Published var selectedSpeach: Int? = nil
    init() {
        
            self.restore()
        NSUbiquitousKeyValueStore.default.synchronize()
        UserDefaults.standard.synchronize()
        if let data = NSUbiquitousKeyValueStore.default.data(forKey: "Mi-Speaks-Speeches") {
            do {
                self.speeches = try PropertyListDecoder().decode([Speech].self, from: data)
            } catch {
                print(error)
                self.speeches = []
            }
        } else if let data = UserDefaults.standard.data(forKey: "Mi-Speaks-Speeches") {
            do {
                self.speeches = try PropertyListDecoder().decode([Speech].self, from: data)
                NSUbiquitousKeyValueStore.default.set(data, forKey: "Mi-Speaks-Speeches")
                NSUbiquitousKeyValueStore.default.synchronize()
            } catch {
                print(error)
                self.speeches = []
            }
        } else {
            self.speeches = []
        }
        
        NotificationCenter.default.addObserver(self, selector: #selector(notificationFromCloud(notification:)), name: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: nil)
    }
    
    func restore() {
        Task.detached {
                ADadta.shared.getAll()?.forEach({ (key: String, value: [Any]?) in
                    guard let string = value else {
                        print("could not parse value")
                        return;
                    }
                let speechKey = key.replacing(
                    "Mi-Speaks-Speech-",
                    with: ""
                ).replacing(
                    ".plist",
                    with: ""
                )
                print(speechKey)
                guard let uuid = UUID(uuidString: speechKey) else {
                    print("could not parse speech uuid")
                    return;
                }
                if self.speeches.contains(where: { $0.id == uuid }) {
                    return;
                }
                    DispatchQueue.main.async {
                        
                    self.speeches.append(Speech(
                        id: uuid,
                        length: (string.first as? String)?.count ?? 0
                    ))
                    self.sync()
                    }
            })
        }
    }
    
    @objc internal func notificationFromCloud(notification: NSNotification) {
        if let data = NSUbiquitousKeyValueStore.default.data(forKey: "Mi-Speaks-Speeches") {
            do {
                self.speeches = try PropertyListDecoder().decode([Speech].self, from: data)
            } catch {
                print(error)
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
}
