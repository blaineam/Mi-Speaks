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
    private var determineChunkFromPlaybackPosition: Int {
        guard self.speechChunks.count > 0 && self.speech.count > 0 else {
            return 0
        }
        let chunk = Int(
            ceil(
                    Double(self.playbackPosition)
                    /
                    Double(self.windowSize)
            )
        )
        return max(0, min(chunk - 1, self.speechChunks.count - 1))
    }
    private var playingChunk: Int = 0
    private var previousChunk: Int = -1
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
    private var initialPosition: Int = 0
    @Published var cursorPercentage: Int?
    @Published var chunkStartPercentage: Int?
    @Published var exportProgress: Float = 0.0
    @Published var isExporting: Bool = false
    @Published var attributedSpeech: AttributedString?
    
    @Published var turbo = false
    @Published var playbackSpeed: Float = 1.0
    
    private var lastUsedVoice: String?;
    
    @Published var playedCount: Int = 0
    
    func calcPlaybackPercentage() -> Int {
        guard self.speech.count > 0 else {
            return 0
        }
        let percent = Int(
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
        return min(percent, 100)
    }
    
    private var speakingSpeech: String = ""
    private var windowSize: Int = 1_000
    private var currentWindow: Int = 0
    private var turboConstant: Float = 1.25
    public var availablePlaybackSpeeds: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
    
    public var voiceNames: [String] {
        usableVoices.map { voice in
            return voice.name
        }
    }

    override init() {
        super.init()
        #if targetEnvironment(macCatalyst)
            windowSize = 10_000
        #else
            if UIDevice.current.model == "iPad" {
                windowSize = 5_000
            } else {
                windowSize = 1_000
            }
        #endif
        self.speech = ADadta.shared.string("Mi-Speaks-Speech") ?? ""
        _ = processSpeechQueue()
        self.setup()
        AVSpeechSynthesisVoice.speechVoices()
        self.synthesizer.delegate = self
        fetchPersonalVoices()
    }
    
    func processSpeechQueue() -> String? {
        guard let defaults = UserDefaults(suiteName: "group.com.blaineam.Mi-Speaks") else {
            print("No Defaults found")
            return nil
        }
        if let newSpeech: String = defaults.string(forKey: "Mi-Speaks-New-Speech") {
            //self.speech = newSpeech
            //ADadta.shared.store(newSpeech, forKey: "Mi-Speaks-Speech")
            defaults.removeObject(forKey: "Mi-Speaks-New-Speech")
            defaults.synchronize()
            //self.stop()
            //self.setup()
            return newSpeech
        }
        return nil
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
        if !self.isSpeaking {
            self.playingChunk = self.determineChunkFromPlaybackPosition
        } else {
            self.playingChunk += 1
        }
        
        if self.speech.count > 0 {
            self.speechChunks = self.speech.split(by: self.windowSize)
            self.speakingSpeech = self.speechChunks[min(self.speechChunks.count - 1, self.playingChunk)]
        }
        
        if !self.isSpeaking && self.speechChunks.count > 0 {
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
            } else if playbackSpeed != 1.0 {
                utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * playbackSpeed)
            }
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            setupCommandCenter()
            self.lastUsedVoice = voice;
            self.initialPosition = self.playbackPosition
            self.synthesizer.speak(utterance)
        } catch let error {
            self.errorDescription = error.localizedDescription
            isShowingSpeakingErrorAlert.toggle()
        }
    }
    
    internal func share(_ voice: String, fileURL: URL) {
        if self.speech.count > 32_767 {
            // Use chunked export for large documents
            shareChunked(voice, fileURL: fileURL)
            return
        }
        
        do {
            if #available(iOS 17.0, *), (voiceByName(name: voice).voiceTraits.contains(.isPersonalVoice) ) {
                throw "Apple prohibts the use of your Personal Voice in this way."
            }
            
            self.setup()
            let utterance = AVSpeechUtterance(string: speech)
            utterance.voice = voiceByName(name: voice)
            
            if turbo {
                utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * turboConstant)
            } else if playbackSpeed != 1.0 {
                utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * playbackSpeed)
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
    
    private func shareChunked(_ voice: String, fileURL: URL) {
        Task {
            do {
                if #available(iOS 17.0, *), (voiceByName(name: voice).voiceTraits.contains(.isPersonalVoice) ) {
                    throw "Apple prohibts the use of your Personal Voice in this way."
                }
                
                DispatchQueue.main.async {
                    self.isExporting = true
                    self.exportProgress = 0.0
                }
                
                // Create chunks using the same logic as playback
                let chunks = self.speech.split(by: 30_000) // Smaller chunks for export
                let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TTS_Export_\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                
                var chunkFiles: [URL] = []
                var outputFormat: AVAudioFormat?
                
                for (index, chunk) in chunks.enumerated() {
                    let chunkURL = tempDir.appendingPathComponent("chunk_\(index).caf")
                    
                    await withCheckedContinuation { continuation in
                        let utterance = AVSpeechUtterance(string: chunk)
                        utterance.voice = self.voiceByName(name: voice)
                        
                        if self.turbo {
                            utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * self.turboConstant)
                        } else if self.playbackSpeed != 1.0 {
                            utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * self.playbackSpeed)
                        }
                        
                        try? FileManager.default.removeItem(at: chunkURL)
                        var chunkOutput: AVAudioFile?
                        var hasWrittenAudio = false
                        
                        self.synthesizer.write(utterance) { buffer in
                            guard let pcmBuffer = buffer as? AVAudioPCMBuffer else { return }
                            if pcmBuffer.frameLength > 0 {
                                do {
                                    if chunkOutput == nil {
                                        chunkOutput = try AVAudioFile(
                                            forWriting: chunkURL,
                                            settings: pcmBuffer.format.settings,
                                            commonFormat: pcmBuffer.format.commonFormat,
                                            interleaved: pcmBuffer.format.isInterleaved
                                        )
                                        if outputFormat == nil {
                                            outputFormat = pcmBuffer.format
                                        }
                                    }
                                    try chunkOutput?.write(from: pcmBuffer)
                                    hasWrittenAudio = true
                                } catch {
                                    DispatchQueue.main.async {
                                        self.errorDescription = error.localizedDescription
                                        self.isShowingSpeakingErrorAlert = true
                                        self.isExporting = false
                                    }
                                }
                            }
                        }
                        
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            if hasWrittenAudio {
                                chunkFiles.append(chunkURL)
                            }
                            self.exportProgress = Float(index + 1) / Float(chunks.count) * 0.8 // 80% for generation
                            continuation.resume()
                        }
                    }
                }
                
                // Merge all chunk files
                guard let format = outputFormat else {
                    throw "Failed to determine audio format"
                }
                try await mergeAudioFiles(chunkFiles, outputURL: fileURL, format: format)
                
                // Cleanup
                try? FileManager.default.removeItem(at: tempDir)
                
                DispatchQueue.main.async {
                    self.exportProgress = 1.0
                    self.isExporting = false
                    
                    let activityVC = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
                    UIApplication.shared.keyWindow?.rootViewController?.present(activityVC, animated: true, completion: nil)
                }
                
            } catch let error {
                DispatchQueue.main.async {
                    self.errorDescription = error.localizedDescription
                    self.isShowingSpeakingErrorAlert = true
                    self.isExporting = false
                    self.exportProgress = 0.0
                }
            }
        }
    }
    
    private func mergeAudioFiles(_ inputFiles: [URL], outputURL: URL, format: AVAudioFormat) async throws {
        try? FileManager.default.removeItem(at: outputURL)
        
        let outputFile = try AVAudioFile(forWriting: outputURL, settings: format.settings)
        
        for (index, inputURL) in inputFiles.enumerated() {
            let inputFile = try AVAudioFile(forReading: inputURL)
            let frameCount = AVAudioFrameCount(inputFile.length)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)!
            
            try inputFile.read(into: buffer)
            try outputFile.write(from: buffer)
            
            DispatchQueue.main.async {
                self.exportProgress = 0.8 + (Float(index + 1) / Float(inputFiles.count) * 0.2) // Last 20% for merging
            }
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
        
        if self.playingChunk != self.previousChunk {
            self.previousChunk = self.playingChunk
            DispatchQueue.main.async {
                self.chunkStartPercentage = self.playingChunk * 100
            }
        }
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
        
        clearHighlight()
        if self.playingChunk >= self.speechChunks.count - 1 && !self.isStopping{
            self.playbackPosition = 0
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            self.isSpeaking = false
            self.isPaused = false
        } else if !self.isStopping {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                self.speak(self.lastUsedVoice ?? "")
            }
        } else {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            self.isStopping = false
            self.isSpeaking = false
            self.isPaused = false
        }
    }
    
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        let chunkposition = (
            self.playingChunk
            *
            self.windowSize
        )
        
        
        self.playbackPosition = chunkposition + (self.initialPosition - chunkposition)
        +
        characterRange.location
        
        self.playedCount = self.playbackPosition + characterRange.length
        
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            
            if self.attributedSpeech == nil || self.attributedSpeech?.characters.count != self.speakingSpeech.count {
                self.attributedSpeech = AttributedString(stringLiteral: self.speakingSpeech)
                self.attributedSpeech?.backgroundColor = .clear
                self.attributedSpeech?.font = .title
            }
            
            let scaledRange = NSRange(location:characterRange.location, length: characterRange.length)
            if let text = self.attributedSpeech, let range = Range(scaledRange, in: text) {
                self.highlight(range)
                
                let percentage = Float(characterRange.location + characterRange.length) / Float(text.characters.count)
                let newPercentage = Int(percentage * 1000)
                
                if abs(newPercentage - (self.cursorPercentage ?? 0)) > 10 {
                    self.cursorPercentage = newPercentage
                }
            }
        }
    }
}

extension String {
    func split(by length: Int) -> [String] {
        guard self.count > length else { return [self] }
        
        var results = [String]()
        var currentStart = self.startIndex
        
        while currentStart < self.endIndex {
            var chunkEnd = self.index(currentStart, offsetBy: length, limitedBy: self.endIndex) ?? self.endIndex
            
            if chunkEnd < self.endIndex {
                let maxSearchBack = min(100, self.distance(from: currentStart, to: chunkEnd))
                var searchIndex = self.index(chunkEnd, offsetBy: -maxSearchBack)
                var lastGoodBreak = chunkEnd
                
                while searchIndex < chunkEnd {
                    let char = self[searchIndex]
                    if char == " " || char == "\n" || char == "." || char == "!" || char == "?" {
                        lastGoodBreak = self.index(after: searchIndex)
                    }
                    searchIndex = self.index(after: searchIndex)
                }
                
                if lastGoodBreak != chunkEnd && lastGoodBreak > currentStart {
                    chunkEnd = lastGoodBreak
                }
            }
            
            results.append(String(self[currentStart..<chunkEnd]))
            currentStart = chunkEnd
        }
        
        return results
    }
}
