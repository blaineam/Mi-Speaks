//
//  TTSRenderer.swift
//  Mi Speaks
//
//  Offline text-to-speech rendering to an audio file, reusing the same
//  AVSpeechSynthesizer.write(_:toBufferCallback:) approach as the in-app
//  share/export feature, but factored behind a protocol so intents can call
//  it and tests can mock the synthesizer (no real audio is ever synthesized
//  in tests).
//
//  Output container is CAF (PCM Float32), matching what the app's existing
//  export pipeline produces from synthesizer buffers.
//

import AVFoundation
import Foundation

/// Abstraction over `AVSpeechSynthesizer`'s buffer-writing API.
protocol SpeechSynthesizing {
    func writeUtterance(_ utterance: AVSpeechUtterance, bufferCallback: @escaping (AVAudioBuffer) -> Void)
}

extension AVSpeechSynthesizer: SpeechSynthesizing {
    func writeUtterance(_ utterance: AVSpeechUtterance, bufferCallback: @escaping (AVAudioBuffer) -> Void) {
        write(utterance, toBufferCallback: bufferCallback)
    }
}

enum TTSRenderError: Error, LocalizedError, Equatable {
    case emptyText
    case personalVoiceProhibited
    case timedOut
    case noAudioProduced
    case invalidRate

    var errorDescription: String? {
        switch self {
        case .emptyText:
            return String(localized: "There is no text to render.")
        case .personalVoiceProhibited:
            return String(localized: "Apple prohibits the use of your Personal Voice in this way.")
        case .timedOut:
            return String(localized: "Audio rendering timed out.")
        case .noAudioProduced:
            return String(localized: "No audio was produced.")
        case .invalidRate:
            return String(localized: "Playback rate must be between 0.5 and 2.0.")
        }
    }
}

final class TTSRenderer {
    /// Chunk size matches the app's existing chunked export.
    static let chunkSize = 5_000
    /// Per-chunk synthesis timeout.
    static let chunkTimeout: TimeInterval = 60
    static let rateRange: ClosedRange<Float> = 0.5...2.0

    /// Factory so each chunk gets a fresh synthesizer (mirrors the app's
    /// export, which avoids memory buildup) and so tests can inject a mock.
    var makeSynthesizer: () -> SpeechSynthesizing

    init(makeSynthesizer: @escaping () -> SpeechSynthesizing = { AVSpeechSynthesizer() }) {
        self.makeSynthesizer = makeSynthesizer
    }

    /// Render `text` with `voice` at `rate` (1.0 = default) into a CAF file
    /// at `outputURL`. Synchronous; call from a background context.
    func render(
        text: String,
        voice: AVSpeechSynthesisVoice?,
        rate: Float = 1.0,
        to outputURL: URL
    ) throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TTSRenderError.emptyText }
        guard Self.rateRange.contains(rate) else { throw TTSRenderError.invalidRate }
        if let voice, voice.voiceTraits.contains(.isPersonalVoice) {
            // Same rule the in-app export enforces.
            throw TTSRenderError.personalVoiceProhibited
        }

        try? FileManager.default.removeItem(at: outputURL)

        let chunks = trimmed.split(by: Self.chunkSize)
        var output: AVAudioFile?
        var wroteFrames = false

        for chunk in chunks {
            var chunkError: Error?
            let done = DispatchSemaphore(value: 0)
            let synthesizer = makeSynthesizer()

            let utterance = AVSpeechUtterance(string: chunk)
            if let voice {
                utterance.voice = voice
            }
            if rate != 1.0 {
                utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * rate)
            }

            synthesizer.writeUtterance(utterance) { buffer in
                guard let pcmBuffer = buffer as? AVAudioPCMBuffer else {
                    done.signal()
                    return
                }
                if pcmBuffer.frameLength > 0 && pcmBuffer.frameCapacity > 0 {
                    do {
                        if output == nil {
                            output = try AVAudioFile(
                                forWriting: outputURL,
                                settings: pcmBuffer.format.settings,
                                commonFormat: .pcmFormatFloat32,
                                interleaved: false
                            )
                        }
                        try output?.write(from: pcmBuffer)
                        wroteFrames = true
                    } catch {
                        chunkError = error
                        done.signal()
                    }
                } else {
                    // Zero-length buffer signals end of utterance.
                    done.signal()
                }
            }

            if done.wait(timeout: .now() + Self.chunkTimeout) == .timedOut {
                throw TTSRenderError.timedOut
            }
            if let chunkError {
                throw chunkError
            }
        }

        guard wroteFrames else { throw TTSRenderError.noAudioProduced }
    }

    /// Suggested output URL in the temporary directory.
    static func temporaryOutputURL(prefix: String = "Mi-Speaks") -> URL {
        let stamp = Date().ISO8601Format().replacingOccurrences(of: ":", with: "-")
        return FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(stamp)-\(UUID().uuidString.prefix(8)).caf")
    }
}
