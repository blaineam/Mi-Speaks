//
//  WatchPlayerModel.swift
//  Mi Speaks Watch
//
//  On-watch TTS playback engine: sentence-chained speech with word-level
//  highlight and progress reporting into the cross-device LWW sync store.
//
//  AUDIO ROUTING (the watch-speaker saga, builds 26→29):
//
//  Build 29: speech is RENDERED to PCM via AVSpeechSynthesizer.write(...)
//  and played through an AVAudioPlayerNode on the app's audio session —
//  .playback category, default mode, DEFAULT route-sharing policy,
//  synchronous setActive(true). That is Apple's documented watch-speaker
//  recipe, and engine/player playback is the only audio path that
//  demonstrably reaches the watch's built-in speaker (it is how every watch
//  app that makes sound from the wrist works). Word highlight is driven by
//  the synthesis word markers against the player node's playback clock.
//
//  Why not just speak()? Three shipped attempts say no:
//  * Builds 26/27 activated the session via the async
//    activate(options:completionHandler:). On watchOS that API exists for
//    one purpose — long-form-audio route selection, which is documented
//    Bluetooth-only (route picker, never the built-in speaker) — so TTS was
//    AirPods-or-silence no matter what policy the category carried.
//  * Build 28 switched to the documented speaker recipe (sync setActive,
//    default policy) but kept live speak() welded to the shared session
//    (usesApplicationAudioSession = true). Still silent on the hardware
//    speaker: AVSpeechSynthesizer's real-time output path has never
//    reliably reached the built-in speaker on Series 4+ hardware (Apple
//    forums thread 653732, unresolved since 2020). The session recipe was
//    right; the live speech playback path was the bug.
//  * Build 29 therefore stops live-speaking entirely: utterances are
//    rendered offline and played as ordinary PCM audio. Routing behaves
//    like any media app — built-in speaker when no Bluetooth output is in
//    use, Bluetooth when one is (watchOS routing to connected AirPods is by
//    design, not a bug).
//  * Last-ditch fallback: if a voice refuses offline rendering (zero PCM
//    frames produced), playback falls back to live speak() on the
//    synthesizer's own auto-managed session (usesApplicationAudioSession =
//    false → default route-sharing policy, speaker-eligible) — never the
//    app's shared media session.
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

// MARK: - Rendered playback (the watch-speaker path)

/// Real playback path on the watch: renders each utterance to PCM with
/// `AVSpeechSynthesizer.write` and plays the buffers through an
/// `AVAudioPlayerNode` on the app's audio session (`audioSessionSpec`:
/// .playback / default mode / DEFAULT route-sharing policy, synchronous
/// `setActive(true)`) — the only audio path that demonstrably reaches the
/// watch's built-in speaker. Emits the standard `AVSpeechSynthesizerDelegate`
/// callbacks (didStart / willSpeakRange / didPause / didContinue / didCancel
/// / didFinish) so `WatchPlayerModel` is agnostic to how audio is produced.
/// See the file header for the build 26→29 routing history.
final class RenderedSpeechSynthesizer: NSObject, SpeakingSynthesizer {

    weak var delegate: AVSpeechSynthesizerDelegate?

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

    /// Renders utterances offline; its real-time output is never used.
    private let renderer = AVSpeechSynthesizer()
    /// Last-ditch live path for voices that refuse offline rendering. On its
    /// own auto-managed session (default policy → speaker-eligible), never
    /// the app's shared media session.
    private lazy var liveFallback: AVSpeechSynthesizer = {
        let synthesizer = AVSpeechSynthesizer()
        synthesizer.usesApplicationAudioSession = false
        return synthesizer
    }()

    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private var connectedFormat: AVAudioFormat?

    /// Cancellation token: bumped by speak()/stopSpeaking(); stale render
    /// callbacks compare against it and bail.
    private var generation = 0
    private var currentUtterance: AVSpeechUtterance?
    private var usingLiveFallback = false

    // Render/playback bookkeeping for the current utterance (main thread).
    private var receivedAnyAudio = false
    private var renderComplete = false
    private var pendingBuffers = 0
    private var totalFrames: AVAudioFramePosition = 0
    private var sampleRate: Double = 0
    private var bytesPerFrame: Int = 1
    private var didEmitStart = false
    private var isPausedNow = false

    // Word-highlight timing.
    private var wordMarkers: [(offset: Int, range: NSRange)] = []
    private var wordTimings: [(time: TimeInterval, range: NSRange)] = []
    private var lastEmittedWordIndex = -1
    private var wordTimer: Timer?

    override init() {
        super.init()
        engine.attach(playerNode)
    }

    deinit {
        wordTimer?.invalidate()
    }

    // MARK: SpeakingSynthesizer

    func speak(_ utterance: AVSpeechUtterance) {
        generation += 1
        let gen = generation
        teardownPlayback()
        currentUtterance = utterance
        usingLiveFallback = false
        activateAudioSession()
        renderer.write(utterance, toBufferCallback: { [weak self] buffer in
            self?.onMain { self?.handleRendered(buffer, utterance: utterance, generation: gen) }
        }, toMarkerCallback: { [weak self] markers in
            self?.onMain { self?.handleMarkers(markers, generation: gen) }
        })
    }

    @discardableResult
    func pauseSpeaking(at boundary: AVSpeechBoundary) -> Bool {
        if usingLiveFallback { return liveFallback.pauseSpeaking(at: boundary) }
        guard currentUtterance != nil else { return false }
        isPausedNow = true
        if engine.isRunning { playerNode.pause() }
        if let utterance = currentUtterance {
            delegate?.speechSynthesizer?(renderer, didPause: utterance)
        }
        return true
    }

    @discardableResult
    func continueSpeaking() -> Bool {
        if usingLiveFallback { return liveFallback.continueSpeaking() }
        guard currentUtterance != nil else { return false }
        isPausedNow = false
        startPlaybackIfPossible()
        if didEmitStart, engine.isRunning { playerNode.play() }
        if let utterance = currentUtterance {
            delegate?.speechSynthesizer?(renderer, didContinue: utterance)
        }
        return true
    }

    @discardableResult
    func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool {
        generation += 1
        if usingLiveFallback {
            usingLiveFallback = false
            currentUtterance = nil
            return liveFallback.stopSpeaking(at: boundary)
        }
        let utterance = currentUtterance
        teardownPlayback()
        if let utterance {
            delegate?.speechSynthesizer?(renderer, didCancel: utterance)
        }
        return utterance != nil
    }

    // MARK: Session

    /// Synchronous activation of the documented watch-speaker session shape.
    /// NEVER the async activate(options:) long-form API — see audioSessionSpec.
    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        let spec = Self.audioSessionSpec
        do {
            try session.setCategory(spec.category, mode: spec.mode, policy: spec.policy, options: [])
            try session.setActive(true)
        } catch {
            // Keep going: engine start is the real gate, and speech through a
            // half-configured session beats silence.
            Swift.print("MiSpeaks audio session activation failed: \(error)")
        }
    }

    // MARK: Render → schedule

    private func handleRendered(_ buffer: AVAudioBuffer, utterance: AVSpeechUtterance, generation gen: Int) {
        guard gen == generation else { return }
        guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
            // Zero-length sentinel buffer = render complete.
            renderComplete = true
            if receivedAnyAudio {
                finalizeWordTimings(utterance: utterance)
                maybeFinishPlayback()
            } else {
                // Voice refused offline rendering — live fallback.
                startLiveFallback(utterance)
            }
            return
        }
        receivedAnyAudio = true
        sampleRate = pcm.format.sampleRate
        bytesPerFrame = max(Int(pcm.format.streamDescription.pointee.mBytesPerFrame), 1)
        guard ensureEngineReady(format: pcm.format) else {
            generation += 1
            teardownPlayback()
            startLiveFallback(utterance)
            return
        }
        totalFrames += AVAudioFramePosition(pcm.frameLength)
        pendingBuffers += 1
        playerNode.scheduleBuffer(pcm, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            self?.onMain {
                guard let self, gen == self.generation else { return }
                self.pendingBuffers -= 1
                self.maybeFinishPlayback()
            }
        }
        startPlaybackIfPossible()
    }

    private func handleMarkers(_ markers: [AVSpeechSynthesisMarker], generation gen: Int) {
        guard gen == generation else { return }
        for marker in markers where marker.mark == .word {
            wordMarkers.append((offset: Int(marker.byteSampleOffset), range: marker.textRange))
        }
    }

    private func ensureEngineReady(format: AVAudioFormat) -> Bool {
        // NB: AVAudioEngine.isAutoShutdownEnabled is macOS-only — unavailable
        // on watchOS — so the engine cannot be told not to idle-shut-down via
        // that API. The engine is instead kept alive by never stopping it
        // between scheduled buffers or between chained sentences (only the
        // player node is paused/stopped), which keeps the speaker route warm.
        if connectedFormat != format {
            engine.connect(playerNode, to: engine.mainMixerNode, format: format)
            connectedFormat = format
        }
        if !engine.isRunning {
            do {
                try engine.start()
            } catch {
                Swift.print("MiSpeaks audio engine start failed: \(error)")
                return false
            }
        }
        // Guard against an output-format mismatch: the player node feeds the
        // main mixer at `format`, but if the hardware output bus settled on a
        // different sample rate the buffers play back garbled or silent. When
        // the mixer's output format diverges from the rendered format, re-pin
        // the player→mixer connection so the engine resamples explicitly.
        let outputFormat = engine.mainMixerNode.outputFormat(forBus: 0)
        if outputFormat.sampleRate > 0,
           outputFormat.sampleRate != format.sampleRate,
           playerNode.outputFormat(forBus: 0).sampleRate != format.sampleRate {
            engine.connect(playerNode, to: engine.mainMixerNode, format: format)
            connectedFormat = format
        }
        return true
    }

    private func startPlaybackIfPossible() {
        guard receivedAnyAudio, !didEmitStart, !isPausedNow, engine.isRunning else { return }
        playerNode.play()
        didEmitStart = true
        startWordTimer()
        if let utterance = currentUtterance {
            delegate?.speechSynthesizer?(renderer, didStart: utterance)
        }
    }

    private func maybeFinishPlayback() {
        guard renderComplete, pendingBuffers == 0, didEmitStart, !usingLiveFallback else { return }
        let utterance = currentUtterance
        teardownPlayback()
        if let utterance {
            delegate?.speechSynthesizer?(renderer, didFinish: utterance)
        }
    }

    private func teardownPlayback() {
        wordTimer?.invalidate()
        wordTimer = nil
        if engine.isRunning, didEmitStart || pendingBuffers > 0 {
            playerNode.stop()
        }
        currentUtterance = nil
        receivedAnyAudio = false
        renderComplete = false
        pendingBuffers = 0
        totalFrames = 0
        didEmitStart = false
        isPausedNow = false
        wordMarkers = []
        wordTimings = []
        lastEmittedWordIndex = -1
    }

    private func startLiveFallback(_ utterance: AVSpeechUtterance) {
        usingLiveFallback = true
        Swift.print("MiSpeaks TTS render produced no audio — falling back to live speech")
        liveFallback.delegate = delegate
        // The original utterance was consumed by write(); enqueue a copy.
        let copy = AVSpeechUtterance(string: utterance.speechString)
        copy.voice = utterance.voice
        copy.rate = utterance.rate
        copy.pitchMultiplier = utterance.pitchMultiplier
        copy.volume = utterance.volume
        currentUtterance = copy
        liveFallback.speak(copy)
    }

    // MARK: Word highlight against the playback clock

    private func startWordTimer() {
        wordTimer?.invalidate()
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            self?.tickWordHighlight()
        }
        RunLoop.main.add(timer, forMode: .common)
        wordTimer = timer
    }

    private func tickWordHighlight() {
        guard didEmitStart, !isPausedNow, let utterance = currentUtterance,
              !wordTimings.isEmpty,
              let nodeTime = playerNode.lastRenderTime,
              let playerTime = playerNode.playerTime(forNodeTime: nodeTime),
              playerTime.sampleRate > 0 else { return }
        let seconds = Double(playerTime.sampleTime) / playerTime.sampleRate
        var index = lastEmittedWordIndex
        while index + 1 < wordTimings.count, wordTimings[index + 1].time <= seconds {
            index += 1
        }
        guard index != lastEmittedWordIndex, index >= 0 else { return }
        lastEmittedWordIndex = index
        delegate?.speechSynthesizer?(
            renderer,
            willSpeakRangeOfSpeechString: wordTimings[index].range,
            utterance: utterance
        )
    }

    /// Convert raw markers to playback times once the render is complete
    /// (the byte-vs-frame disambiguation needs the total frame count). Until
    /// then ticks simply have no timings, which at worst delays the first
    /// highlight by the (sub-second) render time of one sentence.
    private func finalizeWordTimings(utterance: AVSpeechUtterance) {
        if !wordMarkers.isEmpty {
            wordTimings = Self.wordTimings(
                markers: wordMarkers,
                totalFrames: Int(totalFrames),
                bytesPerFrame: bytesPerFrame,
                sampleRate: sampleRate
            )
        }
        if wordTimings.isEmpty, sampleRate > 0 {
            // No markers (voice didn't produce them): distribute the words
            // evenly across the rendered duration.
            wordTimings = Self.estimatedWordTimings(
                for: utterance.speechString,
                duration: Double(totalFrames) / sampleRate
            )
        }
    }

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

    private func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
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
        // Real playback renders to PCM and plays through AVAudioEngine on
        // the documented watch-speaker session — see RenderedSpeechSynthesizer
        // and the file header for why live speak() is never the primary path.
        self.synthesizer = synthesizer ?? RenderedSpeechSynthesizer()
        self.managesAudioSession = managesAudioSession ?? !isMocked
        super.init()
        self.synthesizer.delegate = self
        if self.managesAudioSession {
            self.nowPlaying = NowPlayingController(player: self)
        }
    }

    /// True when playback goes through the rendered-PCM engine path (the
    /// watch-speaker fix); exposed for tests.
    var usesRenderedPlayback: Bool { synthesizer is RenderedSpeechSynthesizer }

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
        // the session synchronously inside speak(), so there is nothing to
        // wedge in and no silent-play ordering hazard.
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
            // the simulator). Playback runs on the app's shared session
            // (RenderedSpeechSynthesizer), so this is the AUTHORITATIVE route.
            // With no Bluetooth output in use it must report the built-in
            // speaker; with AirPods connected watchOS routes there by design.
            let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
                .map { "\($0.portType.rawValue) (\($0.portName))" }
            miSpeaksTTSLog.log("didStart playback route outputs: \(outputs.joined(separator: ", "), privacy: .public)")
            #if DEBUG
            Swift.print("MiSpeaks TTS didStart — playback route outputs: \(outputs)")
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
