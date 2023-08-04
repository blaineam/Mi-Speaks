//
//  Speaker.swift
//  Mi Speaks
//
//  Created by Blaine Miller on 7/16/23.
//

import AVFoundation
import AVKit
import MediaPlayer
import UIKit
import SwiftUI

internal class SpeakEasy: NSObject, ObservableObject {
    internal var errorDescription: String? = nil
    @Published var speech: String = ""
    @Published var speechId: UUID = UUID()
    
    private let synthesizer: AVSpeechSynthesizer = AVSpeechSynthesizer()
    private var usableVoices: [AVSpeechSynthesisVoice] = AVSpeechSynthesisVoice.speechVoices().filter {
        return $0.language.contains(UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first ?? "en")
      }.sorted(by: { a, b in
          a.name < b.name
      })
    @Published var isSpeaking: Bool = false
    @Published var isPaused: Bool = false
    @Published var isShowingSpeakingErrorAlert: Bool = false
    @Published var spokenPosition: Int = 0
    @Published var playbackPosition: Int?
    @Published var attributedSpeech: AttributedString?
    
    @Published var turbo = false
    
    private var speakingSpeech: String = ""
    
    private var windowSize: Int = 1_000
    private var currentWindow: Int = 0
    private var turboConstant: Float = 1.25
    
    public var voiceNames: [String] {
        usableVoices.map { voice in
            return voice.name
        }
    }

    override init() {
        super.init()
        self.speech = UserDefaults.standard.string(forKey: "Mi-Speaks-Speech") ?? ""
        processSpeechQueue()
        self.setup()
        AVSpeechSynthesisVoice.speechVoices()
        self.synthesizer.delegate = self
        fetchPersonalVoices()
    }
    
    func processSpeechQueue() {
        guard let defaults = UserDefaults(suiteName: "group.com.blaineam.Mi-Speaks") else {
            print("No Defaults found")
            return
        }
        if let newSpeech: String = defaults.string(forKey: "Mi-Speaks-New-Speech") {
            self.speech = newSpeech
            UserDefaults.standard.setValue(newSpeech, forKey: "Mi-Speaks-Speech")
            defaults.removeObject(forKey: "Mi-Speaks-New-Speech")
            defaults.synchronize()
            self.stop()
            self.setup()
        }
    }
    
    func fetchPersonalVoices() {
//        if #available(iOS 17.0, *) {
//            AVSpeechSynthesizer.requestPersonalVoiceAuthorization() { status in
//                if status == .authorized {
//                    self.usableVoices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first
//                    }.sorted(by: { a, b in
//                        a.name < b.name
//                    })
//                }
//            }
//        }
        
        self.usableVoices = AVSpeechSynthesisVoice.speechVoices().filter {
            return $0.language.contains(UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first ?? "en")
        }.sorted(by: { a, b in
            a.name < b.name
        })
    }
    
    internal func voiceByName(name: String) -> AVSpeechSynthesisVoice {
        return AVSpeechSynthesisVoice.speechVoices().first(where: { voice in  voice.name == name}) ?? usableVoices.first ?? AVSpeechSynthesisVoice(language: UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first)!
    }
    
    internal func setup() {
        objectWillChange.send()
        UserDefaults.standard.setValue(self.speech, forKey: "Mi-Speaks-Speech")
        if self.speech.count >= self.spokenPosition {
            self.speakingSpeech = String(self.speech[self.speech.index(self.speech.startIndex, offsetBy: self.spokenPosition)...])
        }
        if self.speech.count >= self.windowSize {
            let endIndex = self.speech.index(self.speech.startIndex, offsetBy: self.windowSize)
            self.attributedSpeech = AttributedString(stringLiteral: String(self.speech[...endIndex]))
        } else {
            self.attributedSpeech = AttributedString(stringLiteral: self.speech)
        }
        self.attributedSpeech?.backgroundColor = .clear
        self.attributedSpeech?.font = .title
    }

    internal func speak(_ voice: String) {
        do {
            self.setup()
            let utterance = AVSpeechUtterance(string: speakingSpeech)
            utterance.voice = voiceByName(name: voice)
            if turbo {
                utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * turboConstant)
            }
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            setupCommandCenter()
            self.synthesizer.speak(utterance)
        } catch let error {
            self.errorDescription = error.localizedDescription
            isShowingSpeakingErrorAlert.toggle()
        }
    }
    
    internal func share(_ voice: String, fileURL: URL) {
        do {
//            if #available(iOS 17.0, *), (voiceByName(name: voice).voiceTraits.contains(.isPersonalVoice) ) {
//                throw "Apple prohibts the use of your Personal Voice in this way."
//            }
            
            self.setup()
            let utterance = AVSpeechUtterance(string: speech)
            utterance.voice = voiceByName(name: voice)
            
            if turbo {
                utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * turboConstant)
            }
            try? FileManager.default.removeItem(at: fileURL)
            var output: AVAudioFile?
            synthesizer.write(utterance) {(buffer: AVAudioBuffer) in
                guard let pcmBuffer = buffer as? AVAudioPCMBuffer else {
                    fatalError("unknown buffer type: \(buffer)")
                }
                if pcmBuffer.frameLength > 0 {
                    do{
                        if output == nil {
                            try  output = AVAudioFile(
                                forWriting: fileURL,
                                settings: pcmBuffer.format.settings,
                                commonFormat: pcmBuffer.format.commonFormat,
                                interleaved: pcmBuffer.format.isInterleaved
                            )
                        }
                        try output?.write(from: pcmBuffer)
                    }catch {
                        self.errorDescription = error.localizedDescription
                        self.isShowingSpeakingErrorAlert.toggle()
                    }
                }
            }
            if !self.isShowingSpeakingErrorAlert {
                let activityVC = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
                UIApplication.shared.keyWindow?.rootViewController?.present(activityVC, animated: true, completion: nil)
            }
        } catch let error {
            self.errorDescription = error.localizedDescription
            isShowingSpeakingErrorAlert.toggle()
        }
    }
    
    private func setupCommandCenter() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [MPMediaItemPropertyTitle: "Mi Speaks"]

        let commandCenter = MPRemoteCommandCenter.shared()
        commandCenter.playCommand.isEnabled = true
        commandCenter.pauseCommand.isEnabled = true
        commandCenter.playCommand.addTarget { [weak self] (event) -> MPRemoteCommandHandlerStatus in
            self?.resume()
            return .success
        }
        commandCenter.pauseCommand.addTarget { [weak self] (event) -> MPRemoteCommandHandlerStatus in
            self?.pause()
            return .success
        }
    }
    
    internal func pause() {
        self.isPaused = true
        self.isSpeaking = false
        self.synthesizer.pauseSpeaking(at: .word)
    }
    
    internal func resume() {
        self.isPaused = false
        self.isSpeaking = true
        self.synthesizer.continueSpeaking()
    }
    
    internal func stop() {
        self.isPaused = false
        self.isSpeaking = false
        self.synthesizer.stopSpeaking(at: .immediate)
    }
    
    func highlight(_ currentRange: Range<AttributedString.Index>) {
        clearHighlight()
        self.attributedSpeech?[currentRange].backgroundColor = .accentColor
    }
    
    func clearHighlight() {
        self.attributedSpeech?.backgroundColor = .clear
        currentWindow = 0
    }
}

extension String: LocalizedError {
    public var errorDescription: String? { return self }
}

extension SpeakEasy: AVSpeechSynthesizerDelegate {
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        self.isSpeaking = true
        self.isPaused = false
    }
    
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didPause utterance: AVSpeechUtterance) {
        self.isPaused = true
        self.isSpeaking = false
    }
    
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didContinue utterance: AVSpeechUtterance) {
        self.isSpeaking = true
        self.isPaused = false
    }
    
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        self.isSpeaking = false
        self.isPaused = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        clearHighlight()
    }
    
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        self.isSpeaking = false
        self.isPaused = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        clearHighlight()
        if self.spokenPosition >= self.speech.count - 2 {
            self.spokenPosition = 0
        }
    }
    
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        self.spokenPosition = (self.speech.count - self.speakingSpeech.count) + characterRange.location
        let workingWindow = min(self.speech.count,self.windowSize)
        let scaledChunk = Int(self.spokenPosition / workingWindow)
        
        let scaledStart = self.spokenPosition - Int( scaledChunk * workingWindow)
        objectWillChange.send()
        let startIndex = self.speech.index(self.speech.startIndex, offsetBy: scaledChunk * workingWindow)
        let offset = (scaledChunk * workingWindow) + workingWindow - 1
        
        var endIndex = self.speech.endIndex
        if offset < self.speech.count {
            endIndex = self.speech.index(self.speech.startIndex, offsetBy: offset)
            self.attributedSpeech = AttributedString(stringLiteral: String(self.speech[startIndex...endIndex]))
        } else {
            self.attributedSpeech = AttributedString(stringLiteral: String(self.speech[startIndex...]))
        }
        
        self.attributedSpeech?.backgroundColor = .clear
        self.attributedSpeech?.font = .title
        self.currentWindow = scaledChunk
        let scaledRange = NSRange(location:scaledStart, length: characterRange.length)
        if let text = self.attributedSpeech, let range = Range(scaledRange, in: text) {
            highlight(range)
            let percentage = Float(scaledStart) / Float(text.characters.count)
            self.playbackPosition = Int(percentage * 1000)
        }
        
        if self.spokenPosition + characterRange.length >= self.speech.count - 1 {
            self.spokenPosition = 0
        }
    }
}
