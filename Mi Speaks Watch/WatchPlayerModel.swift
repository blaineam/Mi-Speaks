//
//  WatchPlayerModel.swift
//  Mi Speaks Watch
//
//  On-watch TTS playback engine: sentence-chained AVSpeechSynthesizer with
//  word-level highlight via willSpeakRangeOfSpeechString, background audio
//  session (keeps reading wrist-down, routes to speaker/Bluetooth), and
//  progress reporting into the cross-device LWW sync store.
//
//  Also compiled into the iOS app target so its logic is unit-testable with
//  a mocked synthesizer (no real audio in tests).
//

import AVFoundation
import Combine
import Foundation

/// Abstraction over AVSpeechSynthesizer's playback API so tests can mock it.
protocol SpeakingSynthesizer: AnyObject {
    var delegate: AVSpeechSynthesizerDelegate? { get set }
    func speak(_ utterance: AVSpeechUtterance)
    @discardableResult func pauseSpeaking(at boundary: AVSpeechBoundary) -> Bool
    @discardableResult func continueSpeaking() -> Bool
    @discardableResult func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool
}

extension AVSpeechSynthesizer: SpeakingSynthesizer {}

final class WatchPlayerModel: NSObject, ObservableObject {

    @Published private(set) var sentences: [SentenceParser.Sentence] = []
    @Published private(set) var currentSentenceIndex: Int = 0
    /// Word range within the *current sentence's* text (reader animation).
    @Published private(set) var currentWordRange: NSRange?
    @Published private(set) var isSpeaking = false
    @Published private(set) var isPaused = false

    private(set) var speechID: UUID?
    private(set) var text: String = ""
    private(set) var playbackPosition: Int = 0

    /// Called whenever playback position advances (wired to progress sync).
    var onProgress: ((UUID, Int) -> Void)?

    /// Voice name preference; falls back to system default when absent.
    var preferredVoiceName: String?

    private let synthesizer: SpeakingSynthesizer
    private var isStopping = false
    /// Set when audio session activation should be skipped (tests).
    private let managesAudioSession: Bool

    init(synthesizer: SpeakingSynthesizer? = nil, managesAudioSession: Bool? = nil) {
        let isMocked = synthesizer != nil
        self.synthesizer = synthesizer ?? AVSpeechSynthesizer()
        self.managesAudioSession = managesAudioSession ?? !isMocked
        super.init()
        self.synthesizer.delegate = self
    }

    var progressPercentage: Int {
        guard text.count > 0 else { return 0 }
        return min(Int(Double(playbackPosition) / Double(text.count) * 100), 100)
    }

    // MARK: - Loading

    func load(speechID: UUID, text: String, position: Int) {
        if isSpeaking || isPaused {
            stop()
        }
        self.speechID = speechID
        self.text = text
        self.sentences = SentenceParser.parse(text)
        self.playbackPosition = min(max(0, position), text.count)
        self.currentSentenceIndex = SentenceParser.sentenceIndex(for: self.playbackPosition, in: sentences)
        self.currentWordRange = nil
    }

    /// Deterministic mid-read state for App Store screenshots (see
    /// `WatchScreenshotMode`): renders as if `word` in sentence
    /// `sentenceIndex` were being spoken right now — without making a sound.
    /// No utterance is queued, so transport stays inert.
    func primeForScreenshot(sentenceIndex: Int, highlighting word: String) {
        guard sentences.indices.contains(sentenceIndex) else { return }
        currentSentenceIndex = sentenceIndex
        let sentence = sentences[sentenceIndex].text as NSString
        let found = sentence.range(of: word)
        let range = found.location != NSNotFound
            ? found
            : NSRange(location: 0, length: min(8, sentence.length))
        currentWordRange = range
        playbackPosition = sentences[sentenceIndex].range.location + range.location
        isSpeaking = true
    }

    // MARK: - Transport

    func play() {
        guard !sentences.isEmpty else { return }
        if isPaused {
            resume()
            return
        }
        guard !isSpeaking else { return }
        isStopping = false
        if currentSentenceIndex < 0 || currentSentenceIndex >= sentences.count {
            currentSentenceIndex = 0
        }
        activateAudioSession()
        speakCurrentSentence()
    }

    func pause() {
        isPaused = true
        isSpeaking = false
        synthesizer.pauseSpeaking(at: .word)
        reportProgress()
    }

    func resume() {
        isPaused = false
        isSpeaking = true
        synthesizer.continueSpeaking()
    }

    func stop() {
        isPaused = false
        isSpeaking = false
        isStopping = true
        synthesizer.stopSpeaking(at: .immediate)
        reportProgress()
    }

    // MARK: - Internals

    private func speakCurrentSentence() {
        guard currentSentenceIndex >= 0, currentSentenceIndex < sentences.count else { return }
        let utterance = AVSpeechUtterance(string: sentences[currentSentenceIndex].text)
        if let name = preferredVoiceName,
           let voice = AVSpeechSynthesisVoice.speechVoices().first(where: { $0.name == name }) {
            utterance.voice = voice
        }
        synthesizer.speak(utterance)
    }

    private func activateAudioSession() {
        guard managesAudioSession else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [])
        #if os(watchOS)
        // Async activation lets watchOS route to speaker or Bluetooth and
        // keep the session alive wrist-down (with WKBackgroundModes audio).
        session.activate(options: []) { _, error in
            if let error {
                Swift.print("Watch audio session activation failed: \(error)")
            }
        }
        #else
        try? session.setActive(true)
        #endif
    }

    private func deactivateAudioSession() {
        guard managesAudioSession else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func reportProgress() {
        if let speechID {
            onProgress?(speechID, playbackPosition)
        }
    }

    private func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }
}

// MARK: - AVSpeechSynthesizerDelegate

extension WatchPlayerModel: AVSpeechSynthesizerDelegate {
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        onMain {
            self.isSpeaking = true
            self.isPaused = false
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didPause utterance: AVSpeechUtterance) {
        onMain {
            self.isPaused = true
            self.isSpeaking = false
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didContinue utterance: AVSpeechUtterance) {
        onMain {
            self.isPaused = false
            self.isSpeaking = true
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        onMain {
            self.isSpeaking = false
            self.isPaused = false
            self.currentWordRange = nil
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        onMain {
            guard self.currentSentenceIndex < self.sentences.count else { return }
            // Reader animation: highlight the word inside the current sentence.
            self.currentWordRange = characterRange
            // Track absolute position for cross-device resume.
            let sentenceStart = self.sentences[self.currentSentenceIndex].range.location
            self.playbackPosition = sentenceStart + characterRange.location
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        onMain {
            self.currentWordRange = nil

            if !self.isStopping {
                // Mark the finished sentence fully read.
                if self.currentSentenceIndex < self.sentences.count {
                    let range = self.sentences[self.currentSentenceIndex].range
                    self.playbackPosition = range.location + range.length
                }
                self.reportProgress()

                let nextIndex = self.currentSentenceIndex + 1
                if nextIndex < self.sentences.count {
                    self.currentSentenceIndex = nextIndex
                    self.speakCurrentSentence()
                    return
                }

                // Finished the whole speech.
                self.playbackPosition = self.text.count
                self.reportProgress()
            }

            self.isStopping = false
            self.isSpeaking = false
            self.isPaused = false
            self.deactivateAudioSession()
        }
    }
}
