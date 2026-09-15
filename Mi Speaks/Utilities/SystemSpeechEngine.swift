//
//  SystemSpeechEngine.swift
//  Mi Speaks
//
//  `AVSpeechSynthesizer` behind the `SpeechEngine` seam.
//
//  This engine does NOT require pre-rendering: it is a system service and
//  speaks fine from the background, which is why the reader still drives it
//  live today. It implements `render` anyway, because export, the render-ahead
//  buffer and the watch path all want a file plus word timings, and because a
//  single code path for "produce a clip" is what lets a neural engine drop in
//  beside it later.
//
//  Word timings come from `willSpeakRangeOfSpeechString` markers captured
//  DURING the write, converted to audio offsets from the frame count written
//  so far — the same technique the watch app uses, and the only one available
//  here, since a synthesizer gives no duration model to interrogate.
//

import AVFoundation
import Foundation

final class SystemSpeechEngine: NSObject, SpeechEngine {

    let identifier = "system"

    /// False: AVSpeechSynthesizer speaks live anywhere, background included.
    let requiresPrerendering = false

    /// Always: no GPU is involved, so there is no foreground restriction.
    var canRenderNow: Bool { true }

    /// Per-sentence render timeout. A sentence is small; anything slower than
    /// this has hung rather than "is being slow".
    static let renderTimeout: TimeInterval = 30

    private let makeSynthesizer: () -> AVSpeechSynthesizer
    private let resolveVoice: (String) -> AVSpeechSynthesisVoice?
    private var cancelled = false

    init(
        makeSynthesizer: @escaping () -> AVSpeechSynthesizer = { AVSpeechSynthesizer() },
        resolveVoice: @escaping (String) -> AVSpeechSynthesisVoice? = { name in
            AVSpeechSynthesisVoice.speechVoices().first { $0.name == name }
        }
    ) {
        self.makeSynthesizer = makeSynthesizer
        self.resolveVoice = resolveVoice
        super.init()
    }

    func cancelRendering() {
        cancelled = true
    }

    func render(
        sentence: String,
        voice: String,
        rate: Float,
        to url: URL
    ) throws -> RenderedClip {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SpeechEngineError.emptyText }
        cancelled = false

        let utterance = AVSpeechUtterance(string: trimmed)
        if let resolved = resolveVoice(voice) {
            utterance.voice = resolved
        }
        if rate != 1.0 {
            utterance.rate = min(
                AVSpeechUtteranceMaximumSpeechRate,
                AVSpeechUtteranceDefaultSpeechRate * rate
            )
        }

        try? FileManager.default.removeItem(at: url)

        let synthesizer = makeSynthesizer()
        let collector = MarkerCollector()
        synthesizer.delegate = collector

        var audioFile: AVAudioFile?
        var writeError: Error?
        var totalFrames: AVAudioFrameCount = 0
        var sampleRate: Double = 0
        let finished = DispatchSemaphore(value: 0)
        var settled = false

        // The buffer callback is asynchronous and ends with a ZERO-LENGTH
        // sentinel buffer — that sentinel, not a timer, is what says the render
        // is complete.
        synthesizer.write(utterance) { buffer in
            guard !settled, let pcm = buffer as? AVAudioPCMBuffer else { return }
            if pcm.frameLength == 0 {
                settled = true
                audioFile = nil // flush and close before anyone reads the file
                finished.signal()
                return
            }
            if sampleRate == 0 { sampleRate = pcm.format.sampleRate }
            do {
                if audioFile == nil {
                    audioFile = try AVAudioFile(
                        forWriting: url,
                        settings: pcm.format.settings,
                        commonFormat: .pcmFormatFloat32,
                        interleaved: false
                    )
                }
                try audioFile?.write(from: pcm)
                totalFrames += pcm.frameLength
                collector.noteFrames(Int(totalFrames))
            } catch {
                writeError = error
                settled = true
                audioFile = nil
                finished.signal()
            }
        }

        if finished.wait(timeout: .now() + Self.renderTimeout) == .timedOut {
            synthesizer.delegate = nil
            throw SpeechEngineError.renderFailed("timed out")
        }
        synthesizer.delegate = nil

        if cancelled { throw SpeechEngineError.cancelled }
        if let writeError { throw SpeechEngineError.renderFailed("\(writeError)") }
        guard totalFrames > 0, sampleRate > 0 else {
            throw SpeechEngineError.renderFailed("no audio produced")
        }

        let duration = Double(totalFrames) / sampleRate
        return RenderedClip(
            sentenceIndex: 0,
            url: url,
            duration: duration,
            words: Self.words(
                from: collector.markers,
                totalFrames: Int(totalFrames),
                duration: duration,
                sentence: trimmed
            )
        )
    }

    /// Markers carry the frame offset at which each word began. The end of one
    /// word is the start of the next, and the last runs to the end of the clip.
    static func words(
        from markers: [(frames: Int, range: NSRange)],
        totalFrames: Int,
        duration: TimeInterval,
        sentence: String
    ) -> [SpokenWord] {
        guard totalFrames > 0, duration > 0 else { return [] }
        guard !markers.isEmpty else {
            return estimatedWords(for: sentence, duration: duration)
        }
        let perFrame = duration / Double(totalFrames)
        return markers.enumerated().map { index, marker in
            let start = Double(marker.frames) * perFrame
            let end = index + 1 < markers.count
                ? Double(markers[index + 1].frames) * perFrame
                : duration
            return SpokenWord(range: marker.range, start: start, end: max(end, start))
        }
    }

    /// Fallback when a voice delivers no markers at all: spread words across
    /// the clip by character weight. Coarse, but a highlight that drifts is
    /// better than a reader with no highlight.
    static func estimatedWords(for sentence: String, duration: TimeInterval) -> [SpokenWord] {
        let text = sentence as NSString
        var words: [(NSRange, Int)] = []
        text.enumerateSubstrings(
            in: NSRange(location: 0, length: text.length),
            options: [.byWords, .localized]
        ) { substring, range, _, _ in
            words.append((range, max(substring?.count ?? 1, 1)))
        }
        let total = words.reduce(0) { $0 + $1.1 }
        guard total > 0 else { return [] }
        var elapsed = 0.0
        return words.map { range, weight in
            let span = duration * Double(weight) / Double(total)
            let word = SpokenWord(range: range, start: elapsed, end: elapsed + span)
            elapsed += span
            return word
        }
    }
}

/// Captures `willSpeakRange` markers against the frame count written so far.
private final class MarkerCollector: NSObject, AVSpeechSynthesizerDelegate {
    // Both guarded by `lock`.
    nonisolated(unsafe) private(set) var markers: [(frames: Int, range: NSRange)] = []
    nonisolated(unsafe) private var frames = 0
    private let lock = NSLock()

    func noteFrames(_ count: Int) {
        lock.lock(); frames = count; lock.unlock()
    }

    func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        willSpeakRangeOfSpeechString characterRange: NSRange,
        utterance: AVSpeechUtterance
    ) {
        lock.lock()
        markers.append((frames: frames, range: characterRange))
        lock.unlock()
    }
}
