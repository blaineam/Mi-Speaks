//
//  SentenceParser.swift
//  Mi Speaks
//
//  Single source of truth for splitting speech text into sentences.
//  Used by the iOS reader (SpeakEasy), the ExportSpeechSection intent, and
//  the watchOS player so sentence indices always agree across surfaces.
//

import Foundation

enum SentenceParser {
    struct Sentence: Equatable {
        let text: String
        let range: NSRange
    }

    /// Splits text on actual sentence endings (. ! ?) followed by whitespace
    /// or end-of-string. Behavior is identical to the reader's historical
    /// parsing (ranges are measured in Swift characters, matching playback
    /// position bookkeeping).
    static func parse(_ speech: String) -> [Sentence] {
        guard !speech.isEmpty else { return [] }

        var sentences: [Sentence] = []
        let text = speech as NSString

        // Sentence splitting pattern - only split on actual sentence endings
        // Matches: periods, exclamation marks, or question marks followed by
        // space or end of string. Does NOT split on apostrophes, quotes,
        // hyphens, or any other punctuation.
        let sentencePattern = #"[.!?]+(?:\s+|$)"#
        let regex = try! NSRegularExpression(pattern: sentencePattern)
        let matches = regex.matches(in: speech, range: NSRange(location: 0, length: speech.count))

        var lastEnd = 0
        for match in matches {
            let sentenceEnd = match.range.location + match.range.length
            if sentenceEnd > lastEnd {
                let sentenceRange = NSRange(location: lastEnd, length: sentenceEnd - lastEnd)
                let sentence = text.substring(with: sentenceRange).trimmingCharacters(in: .whitespacesAndNewlines)

                if !sentence.isEmpty {
                    sentences.append(Sentence(text: sentence, range: sentenceRange))
                }
            }
            lastEnd = sentenceEnd
        }

        // Add remaining text if any
        if lastEnd < speech.count {
            let finalRange = NSRange(location: lastEnd, length: speech.count - lastEnd)
            let finalText = text.substring(with: finalRange).trimmingCharacters(in: .whitespacesAndNewlines)
            if !finalText.isEmpty {
                sentences.append(Sentence(text: finalText, range: finalRange))
            }
        }

        return sentences
    }

    /// Finds the index of the sentence containing `position`, mirroring the
    /// reader's lookup behavior (clamped to valid indices).
    static func sentenceIndex(for position: Int, in sentences: [Sentence]) -> Int {
        guard !sentences.isEmpty else { return 0 }
        if position <= 0 { return 0 }

        for (index, sentence) in sentences.enumerated() {
            if position >= sentence.range.location && position < sentence.range.location + sentence.range.length {
                return index
            }
        }

        for (index, sentence) in sentences.enumerated() {
            if position < sentence.range.location {
                return max(0, index - 1)
            }
        }

        return max(0, sentences.count - 1)
    }
}
