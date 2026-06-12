//
//  WatchPlayerModel.swift
//  Mi Speaks Watch
//
//  On-watch TTS playback engine: sentence-chained AVSpeechSynthesizer with
//  word-level highlight via willSpeakRangeOfSpeechString, background audio
//  session (keeps reading wrist-down, routes to speaker/Bluetooth), and
//  progress reporting into the cross-device LWW sync store.
//
//  Playback only starts after the audio session activation completes
//  (watchOS activation is asynchronous) — speaking before that lands is the
//  classic "silent play" failure when no Bluetooth route is connected.
//
//  Also publishes truthful state to the system Now Playing center (Smart
//  Stack tile) and answers remote commands, via NowPlayingController.
//
//  Also compiled into the iOS app target so its logic is unit-testable with
//  a mocked synthesizer (no real audio in tests).
//

import AVFoundation
import Combine
import Foundation
import MediaPlayer

/// Abstraction over AVSpeechSynthesizer's playback API so tests can mock it.
protocol SpeakingSynthesizer: AnyObject {
    var delegate: AVSpeechSynthesizerDelegate? { get set }
    func speak(_ utterance: AVSpeechUtterance)
    @discardableResult func pauseSpeaking(at boundary: AVSpeechBoundary) -> Bool
    @discardableResult func continueSpeaking() -> Bool
    @discardableResult func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool
}

extension AVSpeechSynthesizer: SpeakingSynthesizer {}

// MARK: - Now Playing (Smart Stack truthfulness)

/// Pure mapping from player state to the MPNowPlayingInfoCenter payload —
/// hermetic-testable without touching the system center.
enum NowPlayingMapping {
    static func info(title: String, isPlaying: Bool, position: Int, length: Int) -> [String: Any] {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if length > 0 {
            let fraction = min(max(Double(position) / Double(length), 0), 1)
            info[MPNowPlayingInfoPropertyPlaybackProgress] = Float(fraction)
        }
        return info
    }
}

/// Sink for Now Playing state so tests can observe updates without the
/// system MPNowPlayingInfoCenter.
protocol NowPlayingUpdating: AnyObject {
    func update(title: String, isPlaying: Bool, position: Int, length: Int)
    func clear()
}

/// Publishes player state to MPNowPlayingInfoCenter and answers remote
/// commands (play/pause/toggle + next/previous sentence) so the watchOS
/// Smart Stack Now Playing tile reflects playing vs. paused truthfully.
final class NowPlayingController: NowPlayingUpdating {
    private weak var player: WatchPlayerModel?
    private var commandTargets: [(MPRemoteCommand, Any)] = []

    init(player: WatchPlayerModel) {
        self.player = player
        let center = MPRemoteCommandCenter.shared()
        register(center.playCommand) { $0.play() }
        register(center.pauseCommand) { $0.pause() }
        register(center.togglePlayPauseCommand) { player in
            if player.isSpeaking { player.pause() } else { player.play() }
        }
        register(center.nextTrackCommand) { $0.skipForward() }
        register(center.previousTrackCommand) { $0.skipBackward() }
    }

    deinit {
        for (command, target) in commandTargets {
            command.removeTarget(target)
        }
    }

    private func register(_ command: MPRemoteCommand, action: @escaping (WatchPlayerModel) -> Void) {
        command.isEnabled = true
        let target = command.addTarget { [weak self] _ in
            guard let player = self?.player else { return .commandFailed }
            DispatchQueue.main.async { action(player) }
            return .success
        }
        commandTargets.append((command, target))
    }

    func update(title: String, isPlaying: Bool, position: Int, length: Int) {
        MPNowPlayingInfoCenter.default().nowPlayingInfo =
            NowPlayingMapping.info(title: title, isPlaying: isPlaying, position: position, length: length)
    }

    func clear() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
}

// MARK: - Player model

final class WatchPlayerModel: NSObject, ObservableObject {

    @Published private(set) var sentences: [SentenceParser.Sentence] = []
    @Published private(set) var currentSentenceIndex: Int = 0
    /// Word range within the *current sentence's* text (reader animation).
    @Published private(set) var currentWordRange: NSRange?
    @Published private(set) var isSpeaking = false
    @Published private(set) var isPaused = false
    /// User-facing reason the last play attempt produced no audio.
    @Published private(set) var playbackError: String?

    private(set) var speechID: UUID?
    private(set) var text: String = ""
    private(set) var playbackPosition: Int = 0

    /// Called whenever playback position advances (wired to progress sync).
    var onProgress: ((UUID, Int) -> Void)?

    /// Voice preference: identifier wins (watch settings), name is the
    /// legacy fallback. Missing/unknown values fall back to system default.
    var preferredVoiceIdentifier: String?
    var preferredVoiceName: String?
    /// Speed multiplier over the system default rate (matches the phone's
    /// SpeakEasy.playbackSpeed semantics). 1.0 = default.
    var playbackSpeedMultiplier: Float = 1.0

    /// Title published to the system Now Playing tile.
    var nowPlayingTitle: String = "Mi Speaks"
    /// Injectable for tests; the real controller talks to MPNowPlayingInfoCenter.
    var nowPlaying: NowPlayingUpdating?

    private let synthesizer: SpeakingSynthesizer
    private var isStopping = false
    /// True between a crown/skip scrub that interrupted speech and its commit.
    private var isScrubbing = false
    private var resumeAfterScrub = false
    /// Guards the async session-activation window against double-taps.
    private var isActivating = false
    /// Set when audio session activation should be skipped (tests).
    private let managesAudioSession: Bool

    init(synthesizer: SpeakingSynthesizer? = nil, managesAudioSession: Bool? = nil) {
        let isMocked = synthesizer != nil
        self.synthesizer = synthesizer ?? AVSpeechSynthesizer()
        self.managesAudioSession = managesAudioSession ?? !isMocked
        super.init()
        self.synthesizer.delegate = self
        if self.managesAudioSession {
            // Route through OUR session (category set in activateAudioSession);
            // without this the synthesizer manages a private session and the
            // activation-ordering fix has nothing to act on.
            (self.synthesizer as? AVSpeechSynthesizer)?.usesApplicationAudioSession = true
            self.nowPlaying = NowPlayingController(player: self)
        }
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
        self.playbackError = nil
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
        guard !sentences.isEmpty, !text.isEmpty else {
            playbackError = "Nothing to play yet. Open Mi Speaks on iPhone while online to sync this speech."
            return
        }
        if isPaused {
            resume()
            return
        }
        guard !isSpeaking, !isActivating else { return }
        playbackError = nil
        isStopping = false
        if currentSentenceIndex < 0 || currentSentenceIndex >= sentences.count {
            currentSentenceIndex = 0
        }
        // Speak only AFTER session activation lands — activating
        // asynchronously and speaking immediately is the silent-play bug.
        isActivating = true
        activateAudioSession { [weak self] success, message in
            guard let self else { return }
            self.onMain {
                self.isActivating = false
                guard success else {
                    self.isSpeaking = false
                    self.playbackError = message ?? "Couldn't start audio. Try again."
                    self.publishNowPlaying()
                    return
                }
                self.speakCurrentSentence()
                self.publishNowPlaying()
            }
        }
    }

    func pause() {
        isPaused = true
        isSpeaking = false
        synthesizer.pauseSpeaking(at: .word)
        reportProgress()
        publishNowPlaying()
    }

    func resume() {
        isPaused = false
        isSpeaking = true
        synthesizer.continueSpeaking()
        publishNowPlaying()
    }

    func stop() {
        isPaused = false
        isSpeaking = false
        isStopping = true
        isScrubbing = false
        resumeAfterScrub = false
        synthesizer.stopSpeaking(at: .immediate)
        reportProgress()
        nowPlaying?.clear()
    }

    // MARK: - Scrubbing (crown detents + skip buttons)

    /// Move the read head to a sentence. While speaking, the current
    /// utterance stops and `commitScrub()` resumes speech at the new sentence
    /// (the view debounces the commit so crown detents don't restart speech
    /// on every click). Idle/paused scrubs just reposition.
    func scrub(to index: Int) {
        guard !sentences.isEmpty else { return }
        let clamped = min(max(index, 0), sentences.count - 1)
        if !isScrubbing {
            resumeAfterScrub = isSpeaking && !isPaused
            if isSpeaking || isPaused {
                isScrubbing = true
                synthesizer.stopSpeaking(at: .immediate)
            }
            if isPaused {
                // The paused utterance is gone; settle into idle at the new spot.
                isPaused = false
                isSpeaking = false
            }
        }
        currentSentenceIndex = clamped
        currentWordRange = nil
        playbackPosition = sentences[clamped].range.location
        reportProgress()
        publishNowPlaying()
    }

    /// Finish a scrub gesture: resume speech at the new sentence if the
    /// scrub interrupted active playback.
    func commitScrub() {
        let shouldResume = resumeAfterScrub
        isScrubbing = false
        resumeAfterScrub = false
        guard shouldResume else { return }
        isPaused = false
        speakCurrentSentence()
    }

    func skipForward() {
        scrub(to: currentSentenceIndex + 1)
        commitScrub()
    }

    func skipBackward() {
        scrub(to: currentSentenceIndex - 1)
        commitScrub()
    }

    // MARK: - Internals

    private func speakCurrentSentence() {
        guard currentSentenceIndex >= 0, currentSentenceIndex < sentences.count else { return }
        let utterance = AVSpeechUtterance(string: sentences[currentSentenceIndex].text)
        if let identifier = preferredVoiceIdentifier,
           let voice = AVSpeechSynthesisVoice(identifier: identifier) {
            utterance.voice = voice
        } else if let name = preferredVoiceName,
                  let voice = AVSpeechSynthesisVoice.speechVoices().first(where: { $0.name == name }) {
            utterance.voice = voice
        }
        if playbackSpeedMultiplier != 1.0 {
            utterance.rate = min(
                AVSpeechUtteranceMaximumSpeechRate,
                AVSpeechUtteranceDefaultSpeechRate * playbackSpeedMultiplier
            )
        }
        synthesizer.speak(utterance)
    }

    /// Configure + activate the playback session, then report back. On
    /// watchOS activation is asynchronous; the completion is delivered via
    /// the caller's `onMain` hop.
    private func activateAudioSession(completion: @escaping (Bool, String?) -> Void) {
        guard managesAudioSession else {
            completion(true, nil)
            return
        }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .spokenAudio, options: [])
        } catch {
            completion(false, "Audio setup failed: \(error.localizedDescription)")
            return
        }
        #if os(watchOS)
        // Async activation lets watchOS route to the speaker or Bluetooth and
        // keep the session alive wrist-down (with the audio background mode).
        session.activate(options: []) { success, error in
            if let error {
                Swift.print("Watch audio session activation failed: \(error)")
                completion(false, "Couldn't start audio: \(error.localizedDescription)")
            } else {
                completion(success, success ? nil : "Couldn't start audio. Try again.")
            }
        }
        #else
        do {
            try session.setActive(true)
            completion(true, nil)
        } catch {
            completion(false, "Couldn't start audio: \(error.localizedDescription)")
        }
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

    private func publishNowPlaying() {
        guard !text.isEmpty else {
            nowPlaying?.clear()
            return
        }
        nowPlaying?.update(
            title: nowPlayingTitle,
            isPlaying: isSpeaking && !isPaused,
            position: playbackPosition,
            length: text.count
        )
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
            self.publishNowPlaying()
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didPause utterance: AVSpeechUtterance) {
        onMain {
            self.isPaused = true
            self.isSpeaking = false
            self.publishNowPlaying()
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didContinue utterance: AVSpeechUtterance) {
        onMain {
            self.isPaused = false
            self.isSpeaking = true
            self.publishNowPlaying()
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        onMain {
            // Scrub interruptions keep transport state; commitScrub resumes.
            guard !self.isScrubbing else { return }
            self.isSpeaking = false
            self.isPaused = false
            self.currentWordRange = nil
            self.publishNowPlaying()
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
            if self.isScrubbing { return }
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
                    self.publishNowPlaying()
                    return
                }

                // Finished the whole speech.
                self.playbackPosition = self.text.count
                self.reportProgress()
            }

            self.isStopping = false
            self.isSpeaking = false
            self.isPaused = false
            self.publishNowPlaying()
            self.deactivateAudioSession()
        }
    }
}
