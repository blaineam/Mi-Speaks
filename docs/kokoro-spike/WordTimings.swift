// SPIKE REFERENCE — not a member of any target.
//
// This file lives under docs/ and is deliberately not in the Xcode project.
// `Mi Speaks.xcodeproj` uses classic file references (no synced groups), so
// nothing here is compiled; it is the validated reference implementation to
// port into the app when Studio Voices are built for real. It depends on the
// kokoro-swift and Misaki packages, which the app does not yet link.
//
// Word-level timings for Kokoro, built WITHOUT modifying the upstream package.
//
// Kokoro's duration predictor already emits per-phoneme frame counts
// (`KModel.Output.predDur`), and Misaki's G2P already returns the per-word
// `[MToken]` list. The only thing missing is the join: which predDur slots
// belong to which word. That join is exact, not estimated, because
// `KModel.tokenize` is `[0] + phonemes.compactMap { vocab[$0] } + [0]` — one
// slot per phoneme CHARACTER that exists in the vocab, in order. Replaying
// that same compactMap while tracking the owning token recovers the mapping.
//
// This is what makes Kokoro the right engine for Mi Speaks: the word
// highlight stays frame-accurate instead of being guessed from character
// counts.

import Foundation
import Kokoro
import MLX
import Misaki

public struct WordTiming: Sendable, Equatable {
    /// The word as it appeared in the source text.
    public let text: String
    /// Character range of `text` within the source string.
    public let range: Range<Int>
    public let start: Double
    public let end: Double
}

public struct TimedSpeech {
    public let audio: [Float]
    public let sampleRate: Int
    public let phonemes: String
    public let timings: [WordTiming]

    public var duration: Double {
        sampleRate > 0 ? Double(audio.count) / Double(sampleRate) : 0
    }
}

public enum TimedSynthesizer {

    /// Synthesize `text` and return audio plus a word timing for every word.
    ///
    /// Chunking is done on TOKEN boundaries, not on the joined phoneme string
    /// the way `KPipeline.chunkPhonemes` does it, so a word can never be split
    /// across two forward passes — a split word would produce two partial
    /// timings and a seam in the middle of a highlight.
    public static func synthesize(
        text: String,
        model: KModel,
        voices: VoiceLoader,
        voice: String,
        speed: Float = 1.0,
        sampleRate: Int = 24_000,
        g2p: G2P
    ) throws -> TimedSpeech {
        let (_, tokens) = g2p(text)
        let budget = max(1, model.contextLength - 2)
        let chunks = chunkByToken(tokens, limit: budget)

        var audio: [Float] = []
        var timings: [WordTiming] = []
        var timeOffset = 0.0
        var allPhonemes = ""
        var searchCursor = text.startIndex

        for chunk in chunks {
            let (phonemeString, perToken) = phonemes(for: chunk)
            guard !phonemeString.isEmpty else { continue }

            let style = try voices.styleVector(for: voice, phonemeCount: phonemeString.count)
            let output = try model.forward(phonemes: phonemeString, refS: style, speed: speed)

            let totalFrames = output.predDur.reduce(0, +)
            guard totalFrames > 0 else { continue }
            // Derived, not hardcoded: the decoder's upsample ratio is a
            // function of the istftnet config, and reading it from the output
            // survives a config change.
            let samplesPerFrame = Double(output.audio.count) / Double(totalFrames)

            // predDur[0] is the leading pad token; word frames start after it.
            var frameCursor = output.predDur.first ?? 0
            var slot = 1

            for (token, phonemeText) in zip(chunk, perToken) {
                var wordFrames = 0
                for character in phonemeText where model.vocab[String(character)] != nil {
                    if slot < output.predDur.count {
                        wordFrames += output.predDur[slot]
                    }
                    slot += 1
                }

                let startTime = timeOffset + (Double(frameCursor) * samplesPerFrame / Double(sampleRate))
                frameCursor += wordFrames
                let endTime = timeOffset + (Double(frameCursor) * samplesPerFrame / Double(sampleRate))

                // Punctuation and elided tokens consume frames but are not
                // words to highlight.
                let trimmed = token.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if wordFrames > 0, trimmed.rangeOfCharacter(from: .alphanumerics) != nil {
                    let range = locate(trimmed, in: text, from: &searchCursor)
                    timings.append(
                        WordTiming(text: trimmed, range: range, start: startTime, end: endTime)
                    )
                }
            }

            audio.append(contentsOf: output.audio)
            allPhonemes += phonemeString
            timeOffset += Double(output.audio.count) / Double(sampleRate)
        }

        return TimedSpeech(
            audio: audio, sampleRate: sampleRate, phonemes: allPhonemes, timings: timings
        )
    }

    /// Group tokens so each chunk's phoneme string fits the model's context.
    private static func chunkByToken(_ tokens: [MToken], limit: Int) -> [[MToken]] {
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

    /// The chunk's phoneme string, plus each token's own slice of it — the
    /// same concatenation Misaki performs, kept per-token so durations can be
    /// attributed back.
    private static func phonemes(for chunk: [MToken]) -> (String, [String]) {
        var perToken: [String] = []
        var joined = ""
        for token in chunk {
            let piece = (token.phonemes ?? "") + token.whitespace
            perToken.append(piece)
            joined += piece
        }
        return (joined, perToken)
    }

    /// Where this word sits in the source text, scanning forward so repeated
    /// words map to successive occurrences rather than all to the first.
    private static func locate(
        _ word: String, in text: String, from cursor: inout String.Index
    ) -> Range<Int> {
        guard !word.isEmpty,
              let found = text.range(of: word, range: cursor..<text.endIndex)
        else {
            let start = text.distance(from: text.startIndex, to: cursor)
            return start..<start
        }
        cursor = found.upperBound
        let lower = text.distance(from: text.startIndex, to: found.lowerBound)
        let upper = text.distance(from: text.startIndex, to: found.upperBound)
        return lower..<upper
    }
}
