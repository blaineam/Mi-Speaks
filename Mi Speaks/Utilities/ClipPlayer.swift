//
//  ClipPlayer.swift
//  Mi Speaks
//
//  Plays a document as a sequence of pre-rendered clips, driving the same
//  reader state the live synthesizer path does.
//
//  This is the only way a neural voice can work on iPhone. Metal work from a
//  backgrounded app is killed outright, so a Studio voice cannot be produced
//  once the screen locks — the audio has to already be on disk, and playback
//  has to be a file being played. The same path is used in the FOREGROUND too,
//  deliberately: if live synthesis never exists for this engine, then
//  backgrounding changes nothing about playback, and a whole class of "works
//  until you lock the screen" bugs never gets written.
//
//  The word highlight is replayed against the player clock rather than driven
//  by delegate callbacks — the technique the watch app has used for a while,
//  and the only one available when the audio was rendered minutes ago.
//
//  Audio output is injected so the sequencing, seeking and stall behaviour can
//  be tested without playing anything.
//

import AVFoundation
import Foundation

/// Somewhere to play a file. Abstracted so tests can drive the clock.
protocol ClipAudioOutput: AnyObject {
    var isPlaying: Bool { get }
    var currentTime: TimeInterval { get }
    /// Called when the clip reaches its end.
    var onFinish: (() -> Void)? { get set }

    /// `at` starts partway into the clip, for "read from this word".
    func play(url: URL, rate: Float, at time: TimeInterval) throws
    func pause()
    func resume()
    func stop()
    func set(rate: Float)
}

extension ClipAudioOutput {
    /// From the top, for callers that play a whole clip (voice previews).
    func play(url: URL, rate: Float) throws { try play(url: url, rate: rate, at: 0) }
}

/// `AVAudioPlayer`. `enableRate` gives pitch-corrected speed, so changing
/// speed never re-renders — which matters when a buffer took real compute to
/// fill.
nonisolated final class AVAudioPlayerOutput: NSObject, ClipAudioOutput, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    var onFinish: (() -> Void)?

    var isPlaying: Bool { player?.isPlaying ?? false }
    var currentTime: TimeInterval { player?.currentTime ?? 0 }

    func play(url: URL, rate: Float, at time: TimeInterval) throws {
        let player = try AVAudioPlayer(contentsOf: url)
        #if DEBUG
        if UITestMode.isActive { player.volume = 0 }   // silent UI tests
        #endif
        player.delegate = self
        player.enableRate = true
        player.rate = rate
        player.prepareToPlay()
        // Set AFTER prepareToPlay: preparing resets the playhead, so seeking
        // first would be silently undone and the clip would start from the top.
        if time > 0 { player.currentTime = min(time, max(0, player.duration)) }
        self.player = player
        player.play()
    }

    func pause() { player?.pause() }
    func resume() { player?.play() }
    func stop() {
        player?.stop()
        player?.delegate = nil
        player = nil
    }
    func set(rate: Float) { player?.rate = rate }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        onFinish?()
    }
}

/// Main-thread affine rather than `@MainActor`: `SpeakEasy` is not isolated and
/// is driven from intents and the command centre as well as the UI, so every
/// public method marshals itself instead of forcing hops on every caller.
@MainActor
final class ClipPlayer {

    /// What the reader needs to know. Kept as callbacks rather than
    /// `@Published` so `SpeakEasy` stays the single façade the UI observes.
    struct Callbacks {
        var onSentenceChanged: (Int) -> Void = { _ in }
        var onWordChanged: (NSRange?) -> Void = { _ in }
        var onStateChanged: (Bool, Bool) -> Void = { _, _ in }   // playing, paused
        var onFinished: () -> Void = {}
        /// The buffer ran dry — nothing left to play and nothing being
        /// rendered, which in practice means the app is backgrounded.
        var onStalled: () -> Void = {}
    }

    private let buffer: RenderAheadBuffer
    private let output: ClipAudioOutput
    private let callbacks: Callbacks
    private let tick: TimeInterval

    private var sentences: [String] = []
    private var index = 0
    /// Character offset WITHIN the starting unit that playback should begin at,
    /// consumed by the first clip that plays.
    ///
    /// A tap in the PDF used to start the unit from its first word, because
    /// `start(at:)` takes a unit index and nothing finer — so tapping the
    /// middle of a unit read from its beginning and highlighted a word near
    /// the tap rather than the one tapped.
    private var pendingStartCharacter: Int?
    private var voice = ""
    private var rate: Float = 1.0
    private var speechID = UUID()
    private var currentClip: RenderedClip?
    private var ticker: Timer?

    private(set) var isPlaying = false
    private(set) var isPaused = false
    /// True while waiting for a clip that is not rendered yet.
    private(set) var isStalled = false

    var sentenceIndex: Int { index }
    var bufferedSeconds: TimeInterval { buffer.bufferedSeconds }

    init(
        buffer: RenderAheadBuffer,
        output: ClipAudioOutput = AVAudioPlayerOutput(),
        callbacks: Callbacks = Callbacks(),
        highlightInterval: TimeInterval = 1.0 / 30.0
    ) {
        self.buffer = buffer
        self.output = output
        self.callbacks = callbacks
        self.tick = highlightInterval

        // Run inline when the callback already arrives on the main thread —
        // which is where AVAudioPlayer delivers its delegate calls, and where
        // a synchronous render lands. Hopping through a Task unconditionally
        // defers the work past the current turn, which makes the sequencing
        // untestable and adds a frame of latency to every sentence boundary
        // for no reason.
        self.output.onFinish = { [weak self] in
            Self.onMain { self?.advance() }
        }
        buffer.onClipReady = { [weak self] clip in
            Self.onMain { self?.clipBecameReady(clip) }
        }
        buffer.onRenderingHalted = { [weak self] in
            Self.onMain { self?.renderingHalted() }
        }
    }

    // MARK: - Transport

    func start(
        speechID: UUID,
        sentences: [String],
        at index: Int,
        voice: String,
        rate: Float,
        preparedKey: String? = nil,
        startingAtCharacter character: Int? = nil
    ) {
        Self.onMain { [weak self] in
            self?.startOnMain(
                speechID: speechID, sentences: sentences, at: index,
                voice: voice, rate: rate, preparedKey: preparedKey,
                startingAtCharacter: character
            )
        }
    }

    private func startOnMain(
        speechID: UUID,
        sentences: [String],
        at index: Int,
        voice: String,
        rate: Float,
        preparedKey: String?,
        startingAtCharacter character: Int? = nil
    ) {
        stopOnMain()
        guard !sentences.isEmpty else { return }
        self.speechID = speechID
        self.sentences = sentences
        self.index = min(max(0, index), sentences.count - 1)
        self.voice = voice
        self.rate = rate
        self.pendingStartCharacter = character

        buffer.begin(
            .init(
                speechID: speechID, sentences: sentences, voice: voice,
                rate: 1.0, preparedKey: preparedKey
            ),
            startingAt: self.index
        )
        isPlaying = true
        isPaused = false
        callbacks.onStateChanged(true, false)
        callbacks.onSentenceChanged(self.index)
        playCurrent()
    }

    func pause() { Self.onMain { [weak self] in self?.pauseOnMain() } }

    private func pauseOnMain() {
        guard isPlaying, !isPaused else { return }
        isPaused = true
        output.pause()
        stopTicker()
        callbacks.onStateChanged(true, true)
    }

    func resume() { Self.onMain { [weak self] in self?.resumeOnMain() } }

    private func resumeOnMain() {
        guard isPlaying, isPaused else { return }
        isPaused = false
        callbacks.onStateChanged(true, false)
        if currentClip == nil {
            // Paused while stalled: try again now, asking the buffer too in
            // case what stopped it has been cleared.
            buffer.engineAvailabilityChanged()
            playCurrent()
        } else {
            output.resume()
            startTicker()
        }
    }

    func stop() { Self.onMain { [weak self] in self?.stopOnMain() } }

    private func stopOnMain() {
        let wasActive = isPlaying
        stopTicker()
        output.stop()
        buffer.stop()
        currentClip = nil
        isPlaying = false
        isPaused = false
        isStalled = false
        callbacks.onWordChanged(nil)
        // Only announce a stop that actually stopped something. `start()`
        // stops first, and a spurious "not playing" event ahead of every
        // "playing" event would have the reader flicker its transport.
        if wasActive { callbacks.onStateChanged(false, false) }
    }

    /// Jump to a sentence. Discards the clip in flight and refills from there,
    /// because a buffer full of sentences the user has skipped past is worse
    /// than useless — it is holding memory and delaying what they asked for.
    func seek(to sentenceIndex: Int) {
        Self.onMain { [weak self] in self?.seekOnMain(to: sentenceIndex) }
    }

    private func seekOnMain(to sentenceIndex: Int) {
        guard !sentences.isEmpty else { return }
        let target = min(max(0, sentenceIndex), sentences.count - 1)
        index = target
        output.stop()
        stopTicker()
        currentClip = nil
        callbacks.onSentenceChanged(target)
        callbacks.onWordChanged(nil)
        buffer.advance(to: target)
        if isPlaying, !isPaused { playCurrent() }
    }

    /// Speed changes apply to playback, never to synthesis — re-rendering a
    /// filled buffer because someone nudged a slider would throw away real
    /// compute, and `AVAudioPlayer` corrects pitch for free.
    func set(rate newRate: Float) {
        Self.onMain { [weak self] in
            self?.rate = newRate
            self?.output.set(rate: newRate)
        }
    }

    // MARK: - Sequencing

    private func playCurrent() {
        guard isPlaying, !isPaused, index < sentences.count else { return }
        guard let clip = buffer.clip(at: index) else {
            // Nothing rendered yet. Waiting is correct: the buffer calls back
            // when the clip lands, and if it never does (backgrounded, so
            // rendering is illegal) the reader is told rather than sitting
            // silently.
            isStalled = true
            currentClip = nil
            #if STUDIO_TIMING
            StudioTiming.mark("clip STALLED", "unit \(index), buffer idle=\(buffer.isIdle)")
            #endif
            if buffer.isIdle, !buffer.canMakeProgress {
                callbacks.onStalled()
            }
            return
        }
        isStalled = false
        currentClip = clip
        // Only the unit the caller asked for starts partway in; everything
        // after it plays from the top.
        let offset = pendingStartCharacter.map { Self.time(of: $0, in: clip) } ?? 0
        pendingStartCharacter = nil
        do {
            try output.play(url: clip.url, rate: rate, at: offset)
            #if STUDIO_TIMING
            StudioTiming.mark("clip PLAYING", "unit \(index) from \(String(format: "%.2f", offset))s")
            #endif
            startTicker()
        } catch {
            // A clip that will not play is worse than a missing one: skip it
            // rather than wedging the reader on it.
            advance()
        }
    }

    /// When in `clip` the word covering `character` is spoken.
    ///
    /// Word ranges are relative to the unit's own text, the same space the
    /// caller's offset is converted into. Falls forward to the next word when
    /// the offset lands in whitespace or punctuation, and to the start of the
    /// clip when nothing matches — beginning a moment early is recoverable,
    /// while refusing to play is not.
    nonisolated static func time(of character: Int, in clip: RenderedClip) -> TimeInterval {
        guard character > 0, !clip.words.isEmpty else { return 0 }
        if let containing = clip.words.first(where: {
            character >= $0.range.location && character < $0.range.location + $0.range.length
        }) {
            return containing.start
        }
        if let next = clip.words.first(where: { $0.range.location >= character }) {
            return next.start
        }
        return clip.words.last?.start ?? 0
    }

    private func clipBecameReady(_ clip: RenderedClip) {
        guard isStalled, clip.sentenceIndex == index, isPlaying, !isPaused else { return }
        playCurrent()
    }

    /// Only matters to a player that is waiting; one that is playing finds out
    /// when it reaches the missing clip.
    private func renderingHalted() {
        guard isStalled, isPlaying, !isPaused else { return }
        playCurrent()
    }

    private func advance() {
        stopTicker()
        currentClip = nil
        callbacks.onWordChanged(nil)
        let next = index + 1
        guard next < sentences.count else {
            isPlaying = false
            isPaused = false
            callbacks.onStateChanged(false, false)
            callbacks.onFinished()
            return
        }
        index = next
        callbacks.onSentenceChanged(next)
        buffer.advance(to: next)
        playCurrent()
    }

    /// Run inline when already on the main thread, hop otherwise. Inline
    /// matters: deferring unconditionally adds a frame of latency to every
    /// sentence boundary and makes the sequencing untestable.
    private static func onMain(_ work: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { work() }
        } else {
            Task { @MainActor in work() }
        }
    }

    // MARK: - Highlight

    private func startTicker() {
        stopTicker()
        let timer = Timer(timeInterval: tick, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateHighlight() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    private func updateHighlight() {
        guard let clip = currentClip else { return }
        callbacks.onWordChanged(clip.word(at: output.currentTime)?.range)
    }
}
