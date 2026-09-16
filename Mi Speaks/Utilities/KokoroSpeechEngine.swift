//
//  KokoroSpeechEngine.swift
//  Mi Speaks
//
//  Kokoro-82M behind the `SpeechEngine` seam — the Studio Voices engine.
//
//  Three measured facts from the spike shape everything here:
//
//  1. Metal work from a backgrounded app is ABORTED and can take the process
//     with it, and `UIBackgroundModes=[audio]` grants no exemption. So
//     `requiresPrerendering` is true, `canRenderNow` is gated on the app being
//     active, and the gate is re-checked immediately before submitting.
//  2. MLX holds ~310 MB for the weights but PEAKS AROUND 1.4 GB per render.
//     The buffer cache is capped and cleared after every sentence; without
//     that the app was killed after a single sentence, reproducibly.
//  3. Misaki has no out-of-vocabulary fallback — it returns nil and the word
//     is DELETED from the phoneme stream, 2% of a novel and every character
//     name. `PhonemeSupplement` fills that in, and is consulted ONLY for words
//     Misaki itself failed on.
//
//  Word timings are exact rather than estimated: Kokoro's duration predictor
//  emits per-phoneme frame counts (`KModel.Output.predDur`), and replaying
//  `KModel.tokenize`'s own compactMap maps those slots back to words.
//
//  SIMULATOR: MLX cannot initialise a Metal device in the iOS Simulator — it
//  calls `abort()` inside `mlx::core::metal::Device::Device()`. Merely
//  TOUCHING an MLX API there kills the process, which would take the unit
//  suite and the store-screenshot rigs with it. Every MLX entry point below is
//  behind `isSupported`, and the engine reports itself unavailable in the
//  simulator instead of trying and dying.
//

import AVFoundation
import Foundation
import Kokoro
import Misaki
import MLX
import OSLog
import UIKit

private let timingLog = Logger(subsystem: "com.blaineam.Mi-Speaks", category: "timing")

final class KokoroSpeechEngine: SpeechEngine {

    let identifier = "kokoro"

    /// True: this engine cannot speak live, because it cannot run at all once
    /// the app leaves the foreground.
    let requiresPrerendering = true

    /// Cap on MLX's buffer cache. Without a cap the cache grows across renders
    /// until iOS jetsams the app.
    static let gpuCacheLimit = 48 * 1024 * 1024

    private let foreground: ForegroundState
    private let supplement: PhonemeSupplement
    private let lock = NSLock()
    /// Held for the whole of a render (and of `warmUp`), so only one forward
    /// pass is ever in flight. MLX peaks around 1.4 GB per render; two at once
    /// gets the app jetsammed, which is what happened when the reader's buffer
    /// and Prepare for Offline rendered at the same time. Always taken OUTSIDE
    /// `lock`, never the other way round.
    private let renderLock = NSLock()
    private var model: KModel?
    private var voices: VoiceLoader?
    private var g2pByAccent: [StudioVoice.Accent: G2P] = [:]
    private var cancelled = false

    /// Whether this build can run MLX at all. False in the simulator, where
    /// creating a Metal device aborts the process.
    static var isSupported: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return true
        #endif
    }

    init(
        foreground: ForegroundState = .shared,
        supplement: PhonemeSupplement = .shared
    ) {
        self.foreground = foreground
        self.supplement = supplement
        // Deliberately does NOT touch MLX. Setting the cache limit here reaches
        // into MLX's Metal allocator, which aborts in the simulator, so it is
        // applied when the model is actually loaded on a real device instead.
    }

    /// Foreground AND installed. Anything else and the buffer must not submit.
    var canRenderNow: Bool {
        Self.isSupported && foreground.isActive && StudioVoiceStore.isModelInstalled
    }

    var isModelLoaded: Bool {
        lock.lock(); defer { lock.unlock() }
        return model != nil
    }

    func cancelRendering() {
        lock.lock(); cancelled = true; lock.unlock()
    }

    /// Drop the weights. Called when Studio Voices are switched off or the app
    /// is put under memory pressure — 310 MB resident is not something to hold
    /// while the user is doing something else.
    func unload() {
        lock.lock()
        let hadModel = model != nil
        model = nil
        voices = nil
        g2pByAccent.removeAll()
        lock.unlock()
        // Only reach into MLX if it was ever initialised.
        if hadModel, Self.isSupported { MLX.Memory.clearCache() }
    }

    // MARK: - Warm-up

    /// Load the weights and compile the Metal kernels.
    ///
    /// The first forward pass costs ~4.8 s on a fresh install while Metal
    /// compiles shaders (0.5 s once cached), so this is called during
    /// onboarding or install rather than being left to land on the user's
    /// first tap of Play. Blocking; call off the main thread.
    @discardableResult
    func warmUp() throws -> TimeInterval {
        try warmUp(voice: StudioVoice.default)
    }

    /// Warm for the voice that will actually be used.
    ///
    /// This used to warm `.american` unconditionally, so selecting a British
    /// voice left its 12 MB lexicon to be parsed on the RENDER path — a second
    /// cold start, in front of someone who had just pressed Play and was
    /// already waiting.
    @discardableResult
    func warmUp(voice: String) throws -> TimeInterval {
        guard Self.isSupported else { throw SpeechEngineError.notPermittedRightNow }
        renderLock.lock(); defer { renderLock.unlock() }
        let started = Date()
        let accent = StudioVoice.accent(of: voice)
        let (model, voices, g2p) = try loaded(for: accent)
        var mark = Date()
        // A one-word forward is enough to force kernel compilation.
        let warmVoice = StudioVoice.components(of: voice).first?.id ?? StudioVoice.default
        let style = try voices.styleVector(for: warmVoice, phonemeCount: 8)
        _ = try model.forward(phonemes: g2p("Ready.").phonemes, refS: style, speed: 1.0)
        MLX.Memory.clearCache()
        timingLog.notice(
            "warm-up forward \(Int(Date().timeIntervalSince(mark) * 1000))ms, total \(Int(Date().timeIntervalSince(started) * 1000))ms for \(accent.rawValue, privacy: .public)"
        )
        #if STUDIO_TIMING
        StudioTiming.mark(
            "warm-up done",
            "\(accent.rawValue) forward \(Int(Date().timeIntervalSince(mark) * 1000))ms total \(Int(Date().timeIntervalSince(started) * 1000))ms"
        )
        #endif
        mark = Date()
        return Date().timeIntervalSince(started)
    }

    // MARK: - Rendering

    func render(
        sentence: String,
        voice: String,
        rate: Float,
        to url: URL
    ) throws -> RenderedClip {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        #if STUDIO_TIMING
        let renderBegan = Date()
        StudioTiming.mark("render requested", "\(voice) \(trimmed.count) chars \(trimmed.prefix(28))…")
        defer {
            StudioTiming.mark(
                "render returned",
                "\(Int(Date().timeIntervalSince(renderBegan) * 1000))ms  \(StudioTiming.footprintMB)MB"
            )
        }
        #endif
        guard !trimmed.isEmpty else { throw SpeechEngineError.emptyText }
        guard Self.isSupported else {
            throw SpeechEngineError.renderFailed(
                "Studio voices need a real device: MLX cannot create a Metal device in the simulator"
            )
        }
        guard StudioVoiceStore.isModelInstalled else {
            throw SpeechEngineError.renderFailed("Studio voice model is not installed")
        }
        // Re-check here, not just in the buffer: the app can lose the
        // foreground between being scheduled and actually running, and for a
        // Metal engine that window is the difference between a render and a
        // terminated process.
        guard foreground.isActive else { throw SpeechEngineError.notPermittedRightNow }

        // Serialise here rather than asking every caller to co-operate: the
        // render-ahead buffer, Prepare for Offline and the voice previewer are
        // independent of each other and all legitimately want to render.
        #if STUDIO_TIMING
        let lockWait = Date()
        #endif
        renderLock.lock(); defer { renderLock.unlock() }
        #if STUDIO_TIMING
        let waited = Int(Date().timeIntervalSince(lockWait) * 1000)
        if waited > 50 { StudioTiming.mark("waited for render lock", "\(waited)ms") }
        #endif
        // Re-check after waiting — the app may have been backgrounded while
        // this render sat in the queue, and submitting then is fatal.
        guard foreground.isActive else { throw SpeechEngineError.notPermittedRightNow }

        lock.lock(); cancelled = false; lock.unlock()

        let accent = StudioVoice.accent(of: voice)
        #if STUDIO_TIMING
        var stage = Date()
        func lap(_ what: String) {
            StudioTiming.mark("  stage", "\(what) \(Int(Date().timeIntervalSince(stage) * 1000))ms")
            stage = Date()
        }
        #else
        func lap(_ what: String) {}
        #endif
        let (model, voices, g2p) = try loaded(for: accent)
        lap("loaded")

        // Kokoro takes speed as a synthesis parameter, but Mi Speaks changes
        // speed during playback instead: re-rendering a whole buffer because
        // someone nudged a slider would be absurd, and AVPlayer's
        // time-pitch algorithm handles it without a pitch shift. So the
        // rendered clip is always natural speed.
        _ = rate

        let prepared = supplemented(trimmed, g2p: g2p)
        lap("supplement")
        let tokens = g2p(prepared).tokens
        lap("g2p")
        let chunks = Self.chunk(tokens, limit: max(1, model.contextLength - 2))
        lap("chunked into \(chunks.count)")

        var samples: [Float] = []
        var words: [SpokenWord] = []
        var elapsed = 0.0

        for chunk in chunks {
            if isCancelled { throw SpeechEngineError.cancelled }
            guard foreground.isActive else { throw SpeechEngineError.notPermittedRightNow }

            let phonemes = chunk.map { ($0.phonemes ?? "") + $0.whitespace }
            let joined = phonemes.joined()
            guard !joined.isEmpty else { continue }

            let style = try voices.styleVector(for: voice, phonemeCount: joined.count)
            lap("style, \(joined.count) phonemes")
            let output = try model.forward(phonemes: joined, refS: style, speed: 1.0)
            lap("FORWARD")
            defer {
                MLX.Memory.clearCache()
                lap("clearCache")
            }

            let totalFrames = output.predDur.reduce(0, +)
            guard totalFrames > 0 else { continue }
            // Derived rather than hardcoded from the istftnet config, so a
            // config change cannot silently skew every highlight.
            let samplesPerFrame = Double(output.audio.count) / Double(totalFrames)

            words += Self.timings(
                chunk: chunk,
                pieces: phonemes,
                predDur: output.predDur,
                vocab: model.vocab,
                samplesPerFrame: samplesPerFrame,
                offset: elapsed,
                sentence: trimmed
            )
            samples += output.audio
            elapsed += Double(output.audio.count) / Double(Self.sampleRate)
            lap("timings")
        }

        guard !samples.isEmpty else {
            throw SpeechEngineError.renderFailed("no audio produced")
        }

        try? FileManager.default.removeItem(at: url)
        _ = try AudioWriter.writeWAV(samples: samples, to: url, sampleRate: Self.sampleRate)
        lap("wav, \(samples.count) samples")

        return RenderedClip(
            sentenceIndex: 0,
            url: url,
            duration: Double(samples.count) / Double(Self.sampleRate),
            words: words
        )
    }

    static let sampleRate = 24_000

    private var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    // MARK: - Loading

    private func loaded(
        for accent: StudioVoice.Accent
    ) throws -> (KModel, VoiceLoader, G2P) {
        lock.lock()
        let existing = (model, voices, g2pByAccent[accent])
        lock.unlock()
        if let model = existing.0, let voices = existing.1, let g2p = existing.2 {
            return (model, voices, g2p)
        }

        if existing.0 == nil {
            // The first real MLX touch in the process, and the earliest point
            // at which it is safe: a device, with weights on disk.
            MLX.Memory.cacheLimit = Self.gpuCacheLimit
        }
        var mark = Date()
        let model: KModel
        if let existingModel = existing.0 {
            model = existingModel
        } else {
            model = try KModel(
                configURL: StudioVoiceStore.configURL,
                weightsURL: StudioVoiceStore.weightsURL
            )
            timingLog.notice("weights loaded in \(Int(Date().timeIntervalSince(mark) * 1000))ms")
            #if STUDIO_TIMING
            StudioTiming.mark("weights loaded", "\(Int(Date().timeIntervalSince(mark) * 1000))ms")
            #endif
            mark = Date()
        }
        let voices = existing.1 ?? VoiceLoader(
            baseDirectory: StudioVoiceStore.voicesDirectory, enableDownload: false
        )
        let g2p: G2P
        if let existingG2P = existing.2 {
            g2p = existingG2P
        } else {
            g2p = try G2P(british: accent.isBritish, unk: Self.unknownMarker)
            timingLog.notice(
                "\(accent.rawValue, privacy: .public) lexicon loaded in \(Int(Date().timeIntervalSince(mark) * 1000))ms"
            )
            #if STUDIO_TIMING
            StudioTiming.mark("lexicon loaded", "\(accent.rawValue) \(Int(Date().timeIntervalSince(mark) * 1000))ms")
            #endif
        }

        lock.lock()
        self.model = model
        self.voices = voices
        g2pByAccent[accent] = g2p
        lock.unlock()
        return (model, voices, g2p)
    }

    // MARK: - Out-of-vocabulary words

    /// Give explicit phonemes to the words Misaki could not pronounce, using
    /// the `[word](/phonemes/)` syntax its preprocessor understands.
    ///
    /// The unresolved set comes from Misaki's OWN answer, never from a
    /// re-implemented dictionary check — deciding it ourselves over the raw
    /// lexicon over-annotates and measurably changes the pronunciation of
    /// words that were already right.
    /// A character the G2P emits where it could not resolve something, and
    /// which Kokoro's vocabulary does not contain — so any that survive the
    /// supplement are dropped by `KModel.tokenize`'s own compactMap, exactly as
    /// an empty `unk` would have been.
    ///
    /// The empty marker this used to use made a PARTIAL failure invisible:
    /// "O'Brien" phonemized to "ˈObˌi" plus nothing, which is not empty, so the
    /// word was never offered to the supplement — which has it, correctly, as
    /// ObɹˈIɪn. The name came out as "O-bee" instead.
    static let unknownMarker = "\u{0001}"

    private func supplemented(_ text: String, g2p: G2P) -> String {
        let unresolved = Set(
            g2p(text).tokens
                .filter { token in
                    let phonemes = token.phonemes ?? ""
                    return phonemes.isEmpty || phonemes.contains(Self.unknownMarker)
                }
                .map(\.text)
                .filter { $0.rangeOfCharacter(from: .letters) != nil }
        )
        guard !unresolved.isEmpty else { return text }
        return supplement.annotate(text, unresolved: unresolved)
    }

    // MARK: - Word timings

    /// Group tokens so each chunk's phoneme string fits the model context.
    ///
    /// Chunking is on TOKEN boundaries, not on the joined phoneme string: a
    /// word split across two forward passes would produce two partial timings
    /// and an audible seam mid-word.
    static func chunk(_ tokens: [MToken], limit: Int) -> [[MToken]] {
        var chunks: [[MToken]] = []
        var current: [MToken] = []
        var length = 0
        for token in tokens {
            let piece = ((token.phonemes ?? "") + token.whitespace).count
            if length + piece > limit, !current.isEmpty {
                chunks.append(current)
                current = []
                length = 0
            }
            current.append(token)
            length += piece
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    /// Attribute predicted durations to words.
    ///
    /// `KModel.tokenize` is `[0] + phonemes.compactMap { vocab[$0] } + [0]` —
    /// one duration slot per phoneme CHARACTER present in the vocabulary, in
    /// order. Replaying that same compactMap while tracking the owning token
    /// recovers the mapping exactly, which is why the highlight is frame
    /// accurate rather than guessed from character counts.
    static func timings(
        chunk: [MToken],
        pieces: [String],
        predDur: [Int],
        vocab: [String: Int],
        samplesPerFrame: Double,
        offset: TimeInterval,
        sentence: String
    ) -> [SpokenWord] {
        var result: [SpokenWord] = []
        // predDur[0] belongs to the leading pad token.
        var frameCursor = predDur.first ?? 0
        var slot = 1
        var searchFrom = 0
        let text = sentence as NSString

        for (token, piece) in zip(chunk, pieces) {
            var frames = 0
            for character in piece where vocab[String(character)] != nil {
                if slot < predDur.count { frames += predDur[slot] }
                slot += 1
            }
            let start = offset + Double(frameCursor) * samplesPerFrame / Double(sampleRate)
            frameCursor += frames
            let end = offset + Double(frameCursor) * samplesPerFrame / Double(sampleRate)

            let word = token.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard frames > 0, word.rangeOfCharacter(from: .alphanumerics) != nil else { continue }
            // Locate against the ORIGINAL sentence, scanning forward so a
            // repeated word maps to its own occurrence. The phonemes were
            // produced from a possibly annotated string, whose offsets do not
            // match what the reader displays.
            let searchRange = NSRange(
                location: searchFrom, length: max(0, text.length - searchFrom)
            )
            let found = text.range(of: word, options: [], range: searchRange)
            guard found.location != NSNotFound else { continue }
            searchFrom = found.location + found.length
            result.append(SpokenWord(range: found, start: start, end: max(end, start)))
        }
        return result
    }
}

/// Thread-safe mirror of whether the app is foreground-active.
///
/// `UIApplication.applicationState` is main-thread only, but the render queue
/// needs to consult it on every sentence, so the value is mirrored from
/// notifications instead of being read across threads.
final class ForegroundState: @unchecked Sendable {
    // `active` is guarded by `lock` below; `onChange` is wired once at startup.
    static let shared = ForegroundState()

    private let lock = NSLock()
    private var active: Bool

    /// Notified whenever the answer changes, so the buffer can start or stop.
    nonisolated(unsafe) var onChange: ((Bool) -> Void)?

    init(initiallyActive: Bool = false) {
        active = initiallyActive
        let center = NotificationCenter.default
        for name in [
            UIApplication.didBecomeActiveNotification,
        ] {
            center.addObserver(self, selector: #selector(becameActive), name: name, object: nil)
        }
        for name in [
            UIApplication.willResignActiveNotification,
            UIApplication.didEnterBackgroundNotification,
        ] {
            center.addObserver(self, selector: #selector(resigned), name: name, object: nil)
        }
    }

    var isActive: Bool {
        lock.lock(); defer { lock.unlock() }
        return active
    }

    /// For tests, and for seeding the value at launch before any notification
    /// has been delivered.
    func set(active newValue: Bool) {
        lock.lock()
        let changed = active != newValue
        active = newValue
        lock.unlock()
        if changed { onChange?(newValue) }
    }

    @objc private func becameActive() { set(active: true) }
    /// `willResignActive` is the cutoff rather than `didEnterBackground`:
    /// backgrounding can follow immediately, and a render still in flight at
    /// that point is what kills the process.
    @objc private func resigned() { set(active: false) }
}
