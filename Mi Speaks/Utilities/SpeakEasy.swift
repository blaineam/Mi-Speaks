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
    
    private var speechChunks: [String] = []
    private var playingChunk: Int = 0
    private var currentChunk: Int {
        guard self.speechChunks.count > 0 && self.speech.count > 0 else {
            return 0
        }
        let chunk = Int(
            ceil(
                (
                    Double(self.playbackPosition)
                    /
                    Double(self.speech.count)
                )
                *
                Double(self.speechChunks.count)
            )
        )
        return min(chunk, self.speechChunks.count - 1)
    }
    private var currentChunkPrecise: Int {
        guard self.speechChunks.count > 0 && self.speech.count > 0 else {
            return 0
        }
        let chunk = Int(
            floor(
                (
                    Double(self.playbackPosition)
                    /
                    Double(self.speech.count)
                )
                *
                Double(self.speechChunks.count)
            )
        )
        return min(chunk, self.speechChunks.count - 1)
    }
    
    private let synthesizer: AVSpeechSynthesizer = AVSpeechSynthesizer()
    private var usableVoices: [AVSpeechSynthesisVoice] = AVSpeechSynthesisVoice.speechVoices().filter {
        return $0.language.contains(UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first ?? "en")
      }.sorted(by: { a, b in
          a.name < b.name
      })
    @Published var isSpeaking: Bool = false
    @Published var isPaused: Bool = false
    @Published var isStopping: Bool = false
    @Published var isShowingSpeakingErrorAlert: Bool = false
    @Published var playbackPosition: Int = 0
    @Published var cursorPercentage: Int?
    @Published var attributedSpeech: AttributedString?
    
    @Published var turbo = false
    
    @Published var playbackPercentage: Int = 0
    
    private var lastUsedVoice: String?;
    
    
    private var playedCount: Int = 0
    
    func calcPlaybackPercentage() -> Int {
        guard self.speech.count > 0 else {
            return 0
        }
        return Int(
            (
                Double(
                    self.playbackPosition
                )
                /
                Double(
                    self.speech.count
                )
            )
            *
            100
        )
    }
    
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
        self.speech = ADadta.shared.string("Mi-Speaks-Speech") ?? ""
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
            ADadta.shared.store(newSpeech, forKey: "Mi-Speaks-Speech")
            defaults.removeObject(forKey: "Mi-Speaks-New-Speech")
            defaults.synchronize()
            self.stop()
            self.setup()
        }
    }
    
    func fetchPersonalVoices() {
        if #available(iOS 17.0, *) {
            AVSpeechSynthesizer.requestPersonalVoiceAuthorization() { status in
                if status == .authorized {
                    self.usableVoices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first
                    }.sorted(by: { a, b in
                        a.name < b.name
                    })
                }
            }
        }
        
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
        ADadta.shared.store(self.speech, forKey: "Mi-Speaks-Speech")
        if self.speech.count > 0 {
            self.speechChunks = self.speech.split(by: self.windowSize)
            self.speakingSpeech = self.speechChunks[self.currentChunk]
            self.playingChunk = self.currentChunk
        }
        if !self.isSpeaking && self.speechChunks.count > 0 {
            self.speakingSpeech = self.speechChunks[self.currentChunkPrecise]
            self.playingChunk = self.currentChunkPrecise
            let chunkSpokenPosition = max(0, self.playbackPosition % self.windowSize)
            if (self.speakingSpeech.count - 1 >= chunkSpokenPosition) {
                self.speakingSpeech = String(self.speakingSpeech[self.speakingSpeech.index(self.speakingSpeech.startIndex, offsetBy: chunkSpokenPosition)...])
            }
        }
        self.attributedSpeech = AttributedString(stringLiteral: self.speakingSpeech)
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
            self.lastUsedVoice = voice;
            self.synthesizer.speak(utterance)
        } catch let error {
            self.errorDescription = error.localizedDescription
            isShowingSpeakingErrorAlert.toggle()
        }
    }
    
    internal func share(_ voice: String, fileURL: URL) {
        do {
            if #available(iOS 17.0, *), (voiceByName(name: voice).voiceTraits.contains(.isPersonalVoice) ) {
                throw "Apple prohibts the use of your Personal Voice in this way."
            }
            
            if self.speech.count > 32_767 {
                throw "Speech is too large to share as an audio file, Reduce character count and try again."
            }
            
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
        self.isStopping = true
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
        
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        clearHighlight()
        if self.playedCount >= self.speech.count - 2{
            print("speaking finished")
            self.playbackPosition = 0
            self.playbackPercentage = self.calcPlaybackPercentage()
        } else if !self.isStopping {
            print("speaking next chunk")
            self.speak(self.lastUsedVoice ?? "")
        } else {
            print("speaking stopped")
            self.isStopping = false
        }
        self.isSpeaking = false
        self.isPaused = false
    }
    
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        self.playbackPosition = (
            self.playingChunk
            *
            self.windowSize
        )
        +
        characterRange.location
        self.playedCount = self.playbackPosition + characterRange.length
        self.playbackPercentage = self.calcPlaybackPercentage()
        self.attributedSpeech = AttributedString(stringLiteral: self.speakingSpeech)
        self.attributedSpeech?.backgroundColor = .clear
        self.attributedSpeech?.font = .title
        let scaledRange = NSRange(location:characterRange.location, length: characterRange.length)
        if let text = self.attributedSpeech, let range = Range(scaledRange, in: text) {
            highlight(range)
            let percentage = Float(characterRange.location + characterRange.length) / Float(text.characters.count)
            self.cursorPercentage = Int(percentage * 1000)
        }
    }
}

extension String {
    func split(by length: Int) -> [String] {
        var startIndex = self.startIndex
        var results = [Substring]()

        while startIndex < self.endIndex {
            let endIndex = self.index(startIndex, offsetBy: length, limitedBy: self.endIndex) ?? self.endIndex
            results.append(self[startIndex..<endIndex])
            startIndex = endIndex
        }

        return results.map { String($0) }
    }
}
