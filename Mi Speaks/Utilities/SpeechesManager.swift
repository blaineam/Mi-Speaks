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
    static let userDefaults = UserDefaults(suiteName: "group.com.blaineam.Mi-Speaks")!

    @AppStorage("speeches", store: userDefaults)
    var speeches: [Speech] = []
    
    @Published var selectedSpeach: Int? = nil
    
    func add(speech: String) -> Speech {
        let newSpeech = Speech(length: speech.count)
        ADadta.shared.store(speech, forKey: "Mi-Speaks-Speech-" + newSpeech.id.uuidString)
        self.speeches.append(newSpeech)
        return newSpeech
    }
    
    func remove(at: Int) {
        ADadta.shared.remove("Mi-Speaks-Speech-" + self.speeches[at].id.uuidString)
        self.speeches.remove(at: at)
    }
    
    func remove(id: UUID) {
        ADadta.shared.remove("Mi-Speaks-Speech-" + id.uuidString)
        self.speeches.removeAll { speech in
            return speech.id == id
        }
    }
    
    func update(at: Int, speech: String) {
        ADadta.shared.store(speech, forKey: "Mi-Speaks-Speech-" + self.speeches[at].id.uuidString)
        self.speeches[at].length = speech.count
    }
    
    func update(at: Int, playbackPosition: Int) {
        self.speeches[at].playbackPosition = playbackPosition
    }
    
    func update(id: UUID, speech: String) {
        if let index = self.find(id: id) {
            self.update(at: index, speech: speech)
        } else {
            _ = self.add(speech: speech)
        }
    }
    
    func update(id: UUID, playbackPosition: Int) {
        if let index = self.find(id: id) {
            self.update(at: index, playbackPosition: playbackPosition)
        }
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
