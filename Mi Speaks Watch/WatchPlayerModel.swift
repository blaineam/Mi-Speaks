//
//  WatchPlayerModel.swift
//  Mi Speaks Watch
//
//  On-watch TTS playback engine: sentence-chained speech with word-level
//  highlight and progress reporting into the cross-device LWW sync store.
//
//  AUDIO ROUTING (the watch-speaker saga, builds 26→31):
//
//  Build 31 (the fix): playback is a plain `AVSpeechSynthesizer` driven by
//  live `speak()` on the app's shared audio session. Apple staff guidance is
//  explicit: to produce sound from a watch app, create an utterance and call
//  `speak()` directly. Modern watchOS (11+/26) routes that live speech to the
//  built-in speaker by default WHEN the app's session is active and shaped as
//  .playback / mode .default / route-sharing policy .default (NOT
//  .longFormAudio) — exactly `audioSessionSpec` below. The synthesizer is set
//  to `usesApplicationAudioSession = true` so it speaks on the very session we
//  activate. The session is activated synchronously (`setActive(true)`)
//  immediately before each utterance, and the watch app declares
//  UIBackgroundModes=[audio] so the session stays speaker-eligible. Word
//  highlight is driven straight off the synthesizer's real-time
//  `willSpeakRangeOfSpeechString` delegate callback — more accurate than any
//  reconstructed marker timeline.
//
//  How we got here:
//  * Builds 26/27 activated the session via the async
//    activate(options:completionHandler:) with .longFormAudio. On watchOS
//    that long-form path is documented Bluetooth-only (route picker, never
//    the built-in speaker) — so TTS was AirPods-or-silence.
//  * Builds 29/30 fixed the SESSION (sync setActive, .playback / .default /
//    .default — all correct and KEPT here) but switched playback to
//    `AVSpeechSynthesizer.write(toBufferCallback:)` rendered into an
//    AVAudioEngine/AVAudioPlayerNode. That was the wrong tool:
//    `write(toBufferCallback:)` is for SAVING speech to a file, not real-time
//    playback, and on device it produced SILENCE from a buffer/connection
//    format mismatch (`_outputFormat.channelCount == buffer.format.channelCount`
//    is false). The session was right; rendering-then-playing was the bug.
//  * Build 31 therefore removes the render/engine/playerNode machinery as the
//    playback mechanism and goes back to live `speak()` — on the CORRECT
//    .playback/.default session this time — which is the documented path to
//    the built-in speaker.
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
import os

/// QA/route-diagnostics logger. Unified-logging (not stdout) so the route
/// and word-tick evidence is retrievable from `log show` on the simulator.
private let miSpeaksTTSLog = Logger(subsystem: "com.blaineam.Mi-Speaks.watch", category: "tts")

/// Abstraction over AVSpeechSynthesizer's playback API so tests can mock it.
protocol SpeakingSynthesizer: AnyObject {
    var delegate: AVSpeechSynthesizerDelegate? { get set }
    func speak(_ utterance: AVSpeechUtterance)
    @discardableResult func pauseSpeaking(at boundary: AVSpeechBoundary) -> Bool
    @discardableResult func continueSpeaking() -> Bool
    @discardableResult func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool
}

extension AVSpeechSynthesizer: SpeakingSynthesizer {}

// MARK: - Live playback (the watch-speaker path)

/// Real playback path on the watch: a plain `AVSpeechSynthesizer` driven by
/// live `speak()` on the app's shared audio session. This is the documented
/// way to make a watch app produce sound (Apple staff: "create an utterance
/// and call speak()"). The session is shaped by `audioSessionSpec` (.playback
/// / mode .default / route-sharing policy .default) and activated
/// synchronously before each utterance; `usesApplicationAudioSession = true`
/// pins the synthesizer to that very session so modern watchOS routes the
/// speech to the built-in speaker (when no Bluetooth output is in use).
/// `AVSpeechSynthesizer` already emits the full `AVSpeechSynthesizerDelegate`
/// callback set — including the real-time `willSpeakRangeOfSpeechString` that
/// drives word highlight — so `WatchPlayerModel` is forwarded them directly.
/// See the file header for the build 26→31 routing history.
final class RenderedSpeechSynthesizer: NSObject, SpeakingSynthesizer {

    /// Forwarded to the underlying synthesizer so the model receives every
    /// real-time callback (didStart / willSpeakRange / didPause / didContinue
    /// / didCancel / didFinish) directly from AVSpeechSynthesizer.
    weak var delegate: AVSpeechSynthesizerDelegate? {
        didSet { synthesizer.delegate = delegate }
    }

    /// The audio-session shape playback uses, exposed for tests. The policy
    /// MUST stay `.default`: on watchOS `.longFormAudio` is documented
    /// Bluetooth-only (route picker, never the built-in speaker), while the
    /// default policy routes to the speaker whenever no Bluetooth output is
    /// in use. Activation MUST stay the synchronous `setActive(true)` — the
    /// async `activate(options:completionHandler:)` is watchOS's long-form
    /// (Bluetooth-only) activation.
    struct AudioSessionSpec: Equatable {
        let category: AVAudioSession.Category
        let mode: AVAudioSession.Mode
        let policy: AVAudioSession.RouteSharingPolicy
    }

    static let audioSessionSpec = AudioSessionSpec(
        category: .playback,
        mode: .default,
        policy: .default
    )

    /// The one and only playback engine: live `speak()` on the APP's shared
    /// audio session (the one `activateAudioSession()` configures). Explicitly
    /// `usesApplicationAudioSession = true` (the default) so speech rides the
    /// session we activate — the documented route to the built-in speaker.
    private let synthesizer: AVSpeechSynthesizer = {
        let synthesizer = AVSpeechSynthesizer()
        synthesizer.usesApplicationAudioSession = true
        return synthesizer
    }()

    // MARK: SpeakingSynthesizer

    func speak(_ utterance: AVSpeechUtterance) {
        // Activate the documented watch-speaker session SYNCHRONOUSLY before
        // handing the utterance off, so the route is speaker-eligible the
        // instant speech begins.
        activateAudioSession()
        miSpeaksTTSLog.log(
            "speak() usesApplicationAudioSession=\(self.synthesizer.usesApplicationAudioSession, privacy: .public)"
        )
        synthesizer.speak(utterance)
    }

    @discardableResult
    func pauseSpeaking(at boundary: AVSpeechBoundary) -> Bool {
        synthesizer.pauseSpeaking(at: boundary)
    }

    @discardableResult
    func continueSpeaking() -> Bool {
        synthesizer.continueSpeaking()
    }

    @discardableResult
    func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool {
        synthesizer.stopSpeaking(at: boundary)
    }

    // MARK: Session

    /// Synchronous activation of the documented watch-speaker session shape.
    /// NEVER the async activate(options:) long-form API — see audioSessionSpec.
    /// Logs the activation result and the resulting output route (in Release
    /// too) so the on-device route is retrievable from Console / `log show`.
    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        let spec = Self.audioSessionSpec
        do {
            try session.setCategory(spec.category, mode: spec.mode, policy: spec.policy, options: [])
            try session.setActive(true)
            miSpeaksTTSLog.log("setActive(true) OK")
        } catch {
            miSpeaksTTSLog.error(
                "setActive failed: \(String(describing: error), privacy: .public)"
            )
            // Keep going: speech through a half-configured session beats
            // silence, and a stale-but-active session is often still routable.
            Swift.print("MiSpeaks audio session activation failed: \(error)")
        }
        let outputs = session.currentRoute.outputs
            .map { "\($0.portType.rawValue) (\($0.portName))" }
        miSpeaksTTSLog.log(
            "route outputs after activate: \(outputs.joined(separator: ", "), privacy: .public)"
        )
    }

    // MARK: - Pure word-timing helpers (retained for unit tests)
    //
    // Live `speak()` drives word highlight directly off the real-time
    // `willSpeakRangeOfSpeechString` delegate callback, so these byte/frame
    // marker conversions are no longer used by the playback path. They remain
    // as pure, hermetic functions covered by the existing unit tests.

    /// Pure conversion of word markers to playback times.
    ///
    /// `byteSampleOffset` is documented as a BYTE offset into the rendered
    /// audio, but several OS versions report frame counts instead. Both
    /// interpretations are computed and the one that lands the last word
    /// latest while staying inside the rendered audio wins — self-correcting
    /// either way.
    static func wordTimings(
        markers: [(offset: Int, range: NSRange)],
        totalFrames: Int,
        bytesPerFrame: Int,
        sampleRate: Double
    ) -> [(time: TimeInterval, range: NSRange)] {
        guard sampleRate > 0, totalFrames > 0, !markers.isEmpty else { return [] }
        let maxOffset = markers.map(\.offset).max() ?? 0
        var divisor = Double(max(bytesPerFrame, 1))
        var bestLastTime = -1.0
        for candidate in Set([Double(max(bytesPerFrame, 1)), 1.0]) {
            let lastFrames = Double(maxOffset) / candidate
            if lastFrames <= Double(totalFrames) * 1.02, lastFrames > bestLastTime {
                bestLastTime = lastFrames
                divisor = candidate
            }
        }
        return markers
            .map { (time: Double($0.offset) / divisor / sampleRate, range: $0.range) }
            .sorted { $0.time < $1.time }
    }

    /// Fallback when a voice produces no word markers: even spacing.
    static func estimatedWordTimings(
        for text: String,
        duration: TimeInterval
    ) -> [(time: TimeInterval, range: NSRange)] {
        guard duration > 0 else { return [] }
        let nsText = text as NSString
        var ranges: [NSRange] = []
        nsText.enumerateSubstrings(
            in: NSRange(location: 0, length: nsText.length),
            options: [.byWords, .substringNotRequired]
        ) { _, range, _, _ in
            ranges.append(range)
        }
        guard !ranges.isEmpty else { return [] }
        let step = duration / Double(ranges.count)
        return ranges.enumerated().map { (time: Double($0.offset) * step, range: $0.element) }
    }
}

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
    /// Non-fatal, user-visible note about voice resolution (e.g. a Personal
    /// Voice that can't speak on this device falling back to the default).
    @Published private(set) var voiceNotice: String?

    private(set) var speechID: UUID?
    private(set) var text: String = ""
    private(set) var playbackPosition: Int = 0

    /// Called whenever playback position advances (wired to progress sync).
    var onProgress: ((UUID, Int) -> Void)?

    /// Voice preference: identifier wins (watch settings), name is the
    /// legacy fallback. Missing/unknown values fall back to system default.
    var preferredVoiceIdentifier: String?
    var preferredVoiceName: String?
    /// Last-line guard: a resolved voice that can't actually speak on this
    /// device (Personal Voice without authorization) is dropped with a
    /// visible notice instead of producing a silent fallback. Injectable
    /// for tests.
    var voiceUsable: (AVSpeechSynthesisVoice) -> Bool = { VoiceCatalog.isUsable($0) }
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
    /// False in tests (mocked synthesizer): skip real audio plumbing.
    private let managesAudioSession: Bool

    init(synthesizer: SpeakingSynthesizer? = nil, managesAudioSession: Bool? = nil) {
        let isMocked = synthesizer != nil
        // Real playback is live `speak()` on the app's shared .playback/.default
        // session — the documented path to the watch's built-in speaker. See
        // RenderedSpeechSynthesizer and the file header for the build 26→31
        // history (write(toBufferCallback:) rendering was the silent-on-device
        // mistake that build 31 reverts).
        self.synthesizer = synthesizer ?? RenderedSpeechSynthesizer()
        self.managesAudioSession = managesAudioSession ?? !isMocked
        super.init()
        self.synthesizer.delegate = self
        if self.managesAudioSession {
            self.nowPlaying = NowPlayingController(player: self)
        }
    }

    /// True when playback goes through the real live-`speak()` synthesizer on
    /// the app's shared watch-speaker session (the build-31 fix); exposed for
    /// tests.
    var usesLiveSpeech: Bool { synthesizer is RenderedSpeechSynthesizer }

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
        self.voiceNotice = nil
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
        guard !isSpeaking else { return }
        playbackError = nil
        isStopping = false
        if currentSentenceIndex < 0 || currentSentenceIndex >= sentences.count {
            currentSentenceIndex = 0
        }
        // No async activation window: RenderedSpeechSynthesizer activates
        // the session synchronously inside speak() (then live-speaks on it),
        // so there is nothing to wedge in and no silent-play ordering hazard.
        speakCurrentSentence()
        publishNowPlaying()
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

    // MARK: - Live preference changes

    /// Apply a new voice IMMEDIATELY: mid-speech the current sentence
    /// restarts in the new voice (reusing the scrub machinery — stop, then
    /// resume at the same sentence); idle/paused playback simply uses it on
    /// the next utterance.
    func applyVoice(identifier: String?) {
        let normalized = (identifier?.isEmpty ?? true) ? nil : identifier
        guard normalized != preferredVoiceIdentifier else { return }
        preferredVoiceIdentifier = normalized
        voiceNotice = nil
        restartCurrentSentenceIfActive()
    }

    /// Apply a new speed immediately, with the same restart semantics.
    func applySpeed(multiplier: Float) {
        guard multiplier != playbackSpeedMultiplier else { return }
        playbackSpeedMultiplier = multiplier
        restartCurrentSentenceIfActive()
    }

    private func restartCurrentSentenceIfActive() {
        guard isSpeaking, !isPaused, !sentences.isEmpty else { return }
        scrub(to: currentSentenceIndex)
        commitScrub()
    }

    // MARK: - Internals

    private func speakCurrentSentence() {
        guard currentSentenceIndex >= 0, currentSentenceIndex < sentences.count else { return }
        let utterance = AVSpeechUtterance(string: sentences[currentSentenceIndex].text)
        if let voice = resolvePreferredVoice() {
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

    /// Resolve the preferred voice, refusing voices that can't actually
    /// speak on this device (Personal Voice without per-device
    /// authorization — watchOS reports .unsupported). Returning nil keeps
    /// the system default voice; the refusal is surfaced via `voiceNotice`.
    private func resolvePreferredVoice() -> AVSpeechSynthesisVoice? {
        var resolved: AVSpeechSynthesisVoice?
        if let identifier = preferredVoiceIdentifier,
           let voice = AVSpeechSynthesisVoice(identifier: identifier) {
            resolved = voice
        } else if let name = preferredVoiceName,
                  let voice = AVSpeechSynthesisVoice.speechVoices().first(where: { $0.name == name }) {
            resolved = voice
        }
        guard let resolved else { return nil }
        guard voiceUsable(resolved) else {
            onMain {
                self.voiceNotice = "\(resolved.name) can't speak on this device — using the default voice."
            }
            return nil
        }
        return resolved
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
            // Audio is really flowing — clear any stale playback error.
            self.playbackError = nil
            self.publishNowPlaying()
            // QA route check (logged in Release too, so the route is
            // retrievable from `log show`/Console on REAL hardware — not just
            // the simulator). Live speak() runs on the app's shared session
            // (RenderedSpeechSynthesizer), so this is the AUTHORITATIVE route.
            // With no Bluetooth output in use it must report the built-in
            // speaker; with AirPods connected watchOS routes there by design.
            let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
                .map { "\($0.portType.rawValue) (\($0.portName))" }
            miSpeaksTTSLog.log("didStart — speak() route outputs: \(outputs.joined(separator: ", "), privacy: .public)")
            #if DEBUG
            Swift.print("MiSpeaks TTS didStart — speak() route outputs: \(outputs)")
            #endif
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
            miSpeaksTTSLog.log("didCancel (scrubbing=\(self.isScrubbing, privacy: .public))")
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
            #if DEBUG
            let sentence = self.sentences[self.currentSentenceIndex].text as NSString
            if characterRange.location + characterRange.length <= sentence.length {
                let word = sentence.substring(with: characterRange)
                Swift.print("MiSpeaks TTS word tick: \"\(word)\" \(characterRange)")
                miSpeaksTTSLog.log("word tick: \(word, privacy: .public) \(NSStringFromRange(characterRange), privacy: .public)")
            }
            #endif
            // Track absolute position for cross-device resume.
            let sentenceStart = self.sentences[self.currentSentenceIndex].range.location
            self.playbackPosition = sentenceStart + characterRange.location
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        onMain {
            miSpeaksTTSLog.log("didFinish (scrubbing=\(self.isScrubbing, privacy: .public))")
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
            // The session stays active between sentences and after the
            // speech ends — deactivating .playback mid-chain was a source
            // of the build-26 "silent play" class of bugs.
        }
    }
}
