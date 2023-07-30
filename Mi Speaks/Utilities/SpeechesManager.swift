//
//  SpeechesManager.swift
//  Mi Speaks
//
//  Created by blaine on 7/28/23.
//

import SwiftUI

struct Speech: Codable, Identifiable {
    var id = UUID()
    var manuscript: String = ""
    var playbackPosition: Int = 0
    var playbackPercentage: Int {
        guard self.manuscript.count > 0 else {
            return 0
        }
        return Int(
            (
                Double(
                    self.playbackPosition
                )
                /
                Double(
                    self.manuscript.count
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
        let newSpeech = Speech(manuscript: speech)
        self.speeches.append(newSpeech)
        return newSpeech
    }
    
    func remove(at: Int) {
        self.speeches.remove(at: at)
    }
    
    func remove(id: UUID) {
        self.speeches.removeAll { speech in
            return speech.id == id
        }
    }
    
    func update(at: Int, speech: String) {
        self.speeches[at].manuscript = speech
    }
    
    func update(at: Int, playbackPosition: Int) {
        self.speeches[at].playbackPosition = playbackPosition
    }
    
    func update(id: UUID, speech: String) {
        if let index = self.find(id: id) {
            self.update(at: index, speech: speech)
        } else {
            self.speeches.append(Speech(id: id, manuscript: speech))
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
    
    func find(speech: String) -> Int? {
        return self.speeches.firstIndex { storedSpeech in
            return storedSpeech.manuscript == speech
        }
    }
    
    func find(id: UUID) -> Int? {
        return self.speeches.firstIndex { storedSpeech in
            return storedSpeech.id == id
        }
    }
}
