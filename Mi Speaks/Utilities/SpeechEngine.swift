//
//  SpeechEngine.swift
//  Mi Speaks
//
//  The seam between "what speaks" and "what the reader does with it".
//
//  Today there is exactly one engine — `AVSpeechSynthesizer` — and it can
//  speak live, including from the background, because it is a system service.
//  A neural engine cannot. The Kokoro spike established that Metal work from a
//  backgrounded iOS app is aborted with
//  `kIOGPUCommandBufferCallbackErrorBackgroundExecutionNotPermitted`, that
//  `UIBackgroundModes=[audio]` grants no exemption, and that iOS 26's
//  background-GPU entitlement is iPad-M3-only. The CoreML/ANE alternative is
//  unusable for this workload (62-phoneme input cap against MLX's 510).
//
//  So a neural voice can only be rendered while the app is foreground, and
//  playback in the background has to be a FILE being played. That is the
//  distinction `requiresPrerendering` draws, and it is why this protocol is
//  shaped around producing clips rather than around "speak this now".
//

import AVFoundation
import Foundation

/// A word and the slice of a rendered clip in which it is spoken. Replayed
/// against the player clock to drive the reader's highlight — the same
/// technique the watch app already uses, rather than live delegate callbacks.
struct SpokenWord: Equatable, Codable {
    /// Range within the sentence text, in UTF-16 units (`NSRange` convention,
    /// matching `willSpeakRangeOfSpeechString`).
    let location: Int
    let length: Int
    let start: TimeInterval
    let end: TimeInterval

    var range: NSRange { NSRange(location: location, length: length) }

    init(range: NSRange, start: TimeInterval, end: TimeInterval) {
        self.location = range.location
        self.length = range.length
        self.start = start
        self.end = end
    }
}

/// One rendered sentence on disk, with the timings needed to highlight it.
struct RenderedClip: Equatable {
    let sentenceIndex: Int
    let url: URL
    let duration: TimeInterval
    let words: [SpokenWord]

    /// The word being spoken at `time`, or nil in the gaps.
    func word(at time: TimeInterval) -> SpokenWord? {
        words.first { time >= $0.start && time < $0.end }
    }
}

enum SpeechEngineError: Error, Equatable {
    case emptyText
    case cancelled
    case notPermittedRightNow
    case renderFailed(String)
}

/// Something that can turn a sentence into audio.
///
/// Implementations are used from a background queue and must be safe there.
protocol SpeechEngine: AnyObject {
    /// Stable id, used in cache paths so switching engines cannot serve a clip
    /// rendered by a different one.
    var identifier: String { get }

    /// False for `AVSpeechSynthesizer`, which speaks live anywhere including
    /// the background. True for any GPU-backed neural engine, which can only
    /// render while the app is foreground and must therefore be played back
    /// from disk.
    var requiresPrerendering: Bool { get }

    /// Whether a render may legally start right now. A Metal-backed engine
    /// answers false unless the app is active — submitting anyway does not
    /// merely fail, it gets the process killed.
    var canRenderNow: Bool { get }

    /// Render one sentence to `url`. Synchronous; called off the main thread.
    func render(
        sentence: String,
        voice: String,
        rate: Float,
        to url: URL
    ) throws -> RenderedClip

    /// Best-effort cancellation of in-flight work.
    func cancelRendering()

    /// Load whatever the engine needs before its first render, and return how
    /// long that took. Free for a system synthesizer; for a neural engine it
    /// is a 310 MB weight load plus a one-time Metal shader compile, which is
    /// why it is a protocol member rather than something callers reach into a
    /// concrete engine for.
    @discardableResult
    func warmUp() throws -> TimeInterval

    /// Warm for the voice that will actually be used, so a lexicon the voice
    /// needs is not parsed on the render path.
    @discardableResult
    func warmUp(voice: String) throws -> TimeInterval

    /// Release anything `warmUp` loaded.
    func unload()

    /// Whether the engine is warm right now.
    var isModelLoaded: Bool { get }
}

extension SpeechEngine {
    func cancelRendering() {}

    @discardableResult
    func warmUp() throws -> TimeInterval { 0 }

    @discardableResult
    func warmUp(voice: String) throws -> TimeInterval { try warmUp() }

    func unload() {}

    /// Engines with nothing to load are always ready.
    var isModelLoaded: Bool { true }
}
