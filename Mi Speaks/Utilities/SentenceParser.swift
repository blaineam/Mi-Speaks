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
    /// `boundingSpokenLength: false` reproduces the original splitting, which
    /// had no length bound; only migration of old prepared audio needs it.
    static func parse(_ speech: String, boundingSpokenLength: Bool = true) -> [Sentence] {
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

        return boundingSpokenLength ? sentences.flatMap(splitIfOverlong) : sentences
    }

    /// The longest stretch of SPEECH handed to the renderer as one unit,
    /// in seconds of audio.
    ///
    /// Nothing to do with grammar — it is a latency bound. The render-ahead
    /// buffer renders a whole unit before any of it can play, so the time to
    /// first audio is the time to render one unit, and render cost tracks the
    /// DURATION of the audio produced, not the length of the text.
    ///
    /// This was a character cap first, and that was wrong. Measured against
    /// Kokoro (see `estimatedSpokenSeconds`), seconds-per-character ranges from
    /// 0.061 for prose to 0.254 for an account number — a 4x spread — because
    /// "142.87" is spoken as "one hundred forty-two point eight seven". So a
    /// 280-character cap left a utility bill as a single 26-SECOND unit while
    /// looking perfectly reasonable on prose, which is exactly the documents
    /// that reported "it never starts playing".
    static let maxSpokenSeconds = 7.0

    /// Seconds of speech a piece of text will produce, near enough to bound
    /// render latency.
    ///
    /// Calibrated by rendering real text through Kokoro and dividing: audio
    /// duration is 0.062s per PHONEME within ±5% across prose, tables,
    /// addresses and account numbers, and these two weights reproduce that
    /// from the text alone. Phonemising here would be exact, but the parser
    /// runs on the watch and in App Intents where the lexicon is not loaded,
    /// and sentence indices must agree across all three surfaces.
    ///
    /// Digits dominate: a digit averages seven times a letter. Runs of capitals
    /// are under-estimated, because G2P sometimes spells an acronym out; the
    /// budget above absorbs that.
    ///
    /// Calibrated on English only, which is all Kokoro renders here — Studio
    /// voices are American and British. CJK would be under-estimated by roughly
    /// three times, since one ideograph is a whole syllable rather than a
    /// letter; that costs nothing today because CJK text never reaches this
    /// engine, and wants its own measurement rather than a guessed weight if it
    /// ever does.
    static func estimatedSpokenSeconds(_ text: String) -> Double {
        var seconds = 0.0
        for unit in text.utf16 {
            seconds += isASCIIDigit(unit) ? secondsPerDigit : secondsPerCharacter
        }
        return seconds
    }

    /// Only ASCII digits. Other numeric scripts are not what these documents
    /// contain, and the fast path above must agree with the estimator exactly
    /// or a piece could be measured differently from the budget that cut it.
    private static func isASCIIDigit(_ unit: unichar) -> Bool {
        unit >= 0x30 && unit <= 0x39
    }

    private static let secondsPerDigit = 0.45
    private static let secondsPerCharacter = 0.064

    /// Break an overlong run at the most natural boundary available, and keep
    /// the pieces contiguous — ranges are character offsets the playback
    /// position, the highlight and the page mapping all index into.
    private static func splitIfOverlong(_ sentence: Sentence) -> [Sentence] {
        guard estimatedSpokenSeconds(sentence.text) > maxSpokenSeconds else { return [sentence] }
        let text = sentence.text as NSString
        var pieces: [Sentence] = []
        var offset = 0
        while offset < text.length {
            let length = lengthOfNextPiece(of: text, from: offset)
            pieces.append(piece(of: text, from: offset, length: length, in: sentence))
            offset += length
        }
        return pieces.isEmpty ? [sentence] : pieces
    }

    /// How much of `text` from `offset` fits in one unit, cut at the most
    /// natural boundary inside the budget.
    private static func lengthOfNextPiece(of text: NSString, from offset: Int) -> Int {
        // Grow a window until it would exceed the budget, weighing each unit
        // as it goes so a line of digits is bounded as tightly as its spoken
        // length demands. Reads code units directly rather than slicing a
        // String per character: this runs on the main thread when a document
        // loads, and a book is a million characters.
        var end = offset
        var seconds = 0.0
        while end < text.length {
            let cost = isASCIIDigit(text.character(at: end)) ? secondsPerDigit : secondsPerCharacter
            if seconds + cost > maxSpokenSeconds, end > offset { break }
            seconds += cost
            end += 1
        }
        let remaining = text.length - offset
        if end >= text.length { return remaining }

        let window = NSRange(location: offset, length: end - offset)
        // A line break is a real phrase boundary in exactly the documents this
        // happens to — bills, statements, addresses, lists — where a row is the
        // unit a reader expects anyway. A space is the fallback; a hard cut is
        // the last resort for text with neither (a long URL, CJK without
        // spaces).
        var cut = text.rangeOfCharacter(from: .newlines, options: .backwards, range: window).location
        if cut == NSNotFound || cut <= offset {
            cut = text.rangeOfCharacter(from: .whitespaces, options: .backwards, range: window).location
        }
        if cut == NSNotFound || cut <= offset {
            // A hard cut, so keep it off the inside of a surrogate pair or a
            // combining sequence: the pieces are handed to G2P as text.
            let safe = text.rangeOfComposedCharacterSequence(at: min(end, text.length - 1))
            let boundary = safe.location > offset ? safe.location : end
            return boundary - offset
        }
        return cut - offset + 1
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
