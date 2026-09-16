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

        // Sentence splitting pattern - only split on actual sentence endings.
        // Two families, because they are punctuated differently:
        //
        //  - Latin [.!?] must be FOLLOWED BY whitespace or end of string, which
        //    is what keeps "3.5" and "e.g. this" from splitting.
        //  - CJK 。！？ terminate a sentence on their own and are not followed
        //    by a space. Requiring one left Japanese and Chinese as a SINGLE
        //    sentence for the whole text: no sentence navigation, the slider
        //    pinned at zero, and the entire document handed to the renderer as
        //    one unit.
        //
        // Does NOT split on apostrophes, quotes, hyphens, or any other
        // punctuation.
        let sentencePattern = #"(?:[.!?]+(?:\s+|$)|[。！？]+\s*)"#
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

        return sentences.flatMap(splitIfOverlong)
    }

    /// The longest run of text handed to the renderer as one unit.
    ///
    /// Nothing to do with grammar — it is a latency bound. The render-ahead
    /// buffer renders a whole "sentence" before any of it can play, so the time
    /// to first audio is the time to render one unit. A document with no
    /// sentence-ending punctuation (a résumé, an address block, a list, a poem)
    /// produced ONE sentence for the entire text: measured on device, a single
    /// render took 17.6 SECONDS, during which the app looked like it had simply
    /// failed to start. At roughly 200 characters per second of compute this
    /// keeps first audio near a second for any input.
    static let maxRenderableLength = 280

    /// Break an overlong run at the most natural boundary available, and keep
    /// the pieces contiguous — ranges are character offsets the playback
    /// position, the highlight and the page mapping all index into.
    private static func splitIfOverlong(_ sentence: Sentence) -> [Sentence] {
        guard sentence.range.length > maxRenderableLength else { return [sentence] }
        let text = sentence.text as NSString
        var pieces: [Sentence] = []
        var offset = 0
        while offset < text.length {
            let remaining = text.length - offset
            if remaining <= maxRenderableLength {
                pieces.append(piece(of: text, from: offset, length: remaining, in: sentence))
                break
            }
            let window = NSRange(location: offset, length: maxRenderableLength)
            // A line break is a real phrase boundary in exactly the documents
            // this happens to; a space is the fallback; a hard cut is the last
            // resort for text with neither (a long URL, CJK without spaces).
            var cut = text.rangeOfCharacter(from: .newlines, options: .backwards, range: window).location
            if cut == NSNotFound || cut <= offset {
                cut = text.rangeOfCharacter(from: .whitespaces, options: .backwards, range: window).location
            }
            let length = (cut == NSNotFound || cut <= offset)
                ? maxRenderableLength
                : cut - offset + 1
            pieces.append(piece(of: text, from: offset, length: length, in: sentence))
            offset += length
        }
        return pieces.isEmpty ? [sentence] : pieces
    }

    private static func piece(
        of text: NSString, from offset: Int, length: Int, in sentence: Sentence
    ) -> Sentence {
        let slice = text.substring(with: NSRange(location: offset, length: length))
        return Sentence(
            text: slice.trimmingCharacters(in: .whitespacesAndNewlines),
            range: NSRange(location: sentence.range.location + offset, length: length)
        )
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
