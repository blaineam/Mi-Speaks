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
    /// `boundingSpokenLength: false` and `joiningLeaders: false` reproduce
    /// earlier splitting — no length bound, and dot leaders split at every dot
    /// — which only migration of old prepared audio needs.
    static func parse(
        _ speech: String, boundingSpokenLength: Bool = true, joiningLeaders: Bool = true
    ) -> [Sentence] {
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
            if joiningLeaders, isLeader(match.range, in: text) { continue }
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

        if joiningLeaders { sentences = joiningUnspeakable(sentences, in: text) }
        guard boundingSpokenLength else { return sentences }
        return sentences.flatMap { splitIfOverlong($0, dotsAreFree: joiningLeaders) }
    }

    /// Whether a match is a dot in a leader — the `. . . .` or `.......` that
    /// joins a table-of-contents entry to its page number — rather than the end
    /// of a sentence.
    ///
    /// Every `. ` used to end a sentence, so a book's table of contents became
    /// hundreds of one-dot "sentences": the reader showed a column of dots,
    /// and each was spoken, or rendered, on its own. A leader is four or more
    /// dots together, or dots with whitespace between them; three together is
    /// an ellipsis and still ends a sentence.
    private static func isLeader(_ range: NSRange, in text: NSString) -> Bool {
        let match = text.substring(with: range)
        let terminator = match.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !terminator.isEmpty, terminator.allSatisfy({ $0 == "." }) else { return false }
        if terminator.count >= 4 { return true }
        // Continues: the next visible character is another dot.
        var after = range.location + range.length
        while after < text.length, isSpace(text.character(at: after)) { after += 1 }
        if after < text.length, text.character(at: after) == dot,
           range.length > terminator.count { return true }
        // Ends a run: whitespace, then a dot, right before this one.
        var before = range.location - 1
        var sawSpace = false
        while before >= 0, isSpace(text.character(at: before)) { sawSpace = true; before -= 1 }
        return sawSpace && before >= 0 && text.character(at: before) == dot
    }

    private static let dot = unichar(UInt8(ascii: "."))

    private static func isSpace(_ unit: unichar) -> Bool {
        unit == 0x20 || unit == 0x09 || unit == 0xA0
    }

    /// Fold a "sentence" with nothing to say — no letters, no digits: a stray
    /// dot, `* * *` — into its neighbour, keeping ranges contiguous.
    private static func joiningUnspeakable(_ sentences: [Sentence], in text: NSString) -> [Sentence] {
        var result: [Sentence] = []
        var pendingStart: Int?
        for sentence in sentences {
            let speakable = sentence.text.unicodeScalars.contains {
                CharacterSet.alphanumerics.contains($0)
            }
            if !speakable {
                if let previous = result.popLast() {
                    result.append(joined(previous.range.location,
                                         sentence.range.location + sentence.range.length, in: text))
                } else {
                    pendingStart = pendingStart ?? sentence.range.location
                }
                continue
            }
            if let start = pendingStart {
                result.append(joined(start, sentence.range.location + sentence.range.length, in: text))
                pendingStart = nil
            } else {
                result.append(sentence)
            }
        }
        if let start = pendingStart {
            let end = sentences.last.map { $0.range.location + $0.range.length } ?? start
            result.append(joined(start, end, in: text))
        }
        return result
    }

    private static func joined(_ start: Int, _ end: Int, in text: NSString) -> Sentence {
        let range = NSRange(location: start, length: end - start)
        return Sentence(
            text: text.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines),
            range: range
        )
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
    ///
    /// Ten seconds, not seven. At seven, any prose sentence past about 110
    /// characters was cut in two — the reader showed one sentence as two rows,
    /// and the voice paused mid-sentence — and long sentences are ordinary in
    /// books. On device a Release render costs about 11.5ms per character, so
    /// ten seconds is at worst about 1.8s to first audio.
    static let maxSpokenSeconds = 10.0

    /// The bound earlier splitting used, which migration must reproduce.
    static let legacyMaxSpokenSeconds = 7.0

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
    static func estimatedSpokenSeconds(_ text: String, dotsAreFree: Bool = true) -> Double {
        var seconds = 0.0
        for unit in text.utf16 { seconds += cost(of: unit, dotsAreFree: dotsAreFree) }
        return seconds
    }

    /// A dot costs nothing: a voice doesn't say it, and a table of contents's
    /// dot leaders counted as speech made every entry "too long" and cut it
    /// in two, leaving its page number stranded on a unit of its own.
    private static func cost(of unit: unichar, dotsAreFree: Bool) -> Double {
        if dotsAreFree, unit == dot { return 0 }
        return isASCIIDigit(unit) ? secondsPerDigit : secondsPerCharacter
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
    private static func splitIfOverlong(_ sentence: Sentence, dotsAreFree: Bool) -> [Sentence] {
        let budget = dotsAreFree ? maxSpokenSeconds : legacyMaxSpokenSeconds
        guard estimatedSpokenSeconds(sentence.text, dotsAreFree: dotsAreFree) > budget
        else { return [sentence] }
        let text = sentence.text as NSString
        var pieces: [Sentence] = []
        var offset = 0
        while offset < text.length {
            let length = lengthOfNextPiece(of: text, from: offset, dotsAreFree: dotsAreFree)
            pieces.append(piece(of: text, from: offset, length: length, in: sentence))
            offset += length
        }
        return pieces.isEmpty ? [sentence] : pieces
    }

    /// How much of `text` from `offset` fits in one unit, cut at the most
    /// natural boundary inside the budget.
    private static func lengthOfNextPiece(of text: NSString, from offset: Int, dotsAreFree: Bool) -> Int {
        // Grow a window until it would exceed the budget, weighing each unit
        // as it goes so a line of digits is bounded as tightly as its spoken
        // length demands. Reads code units directly rather than slicing a
        // String per character: this runs on the main thread when a document
        // loads, and a book is a million characters.
        let budget = dotsAreFree ? maxSpokenSeconds : legacyMaxSpokenSeconds
        var end = offset
        var seconds = 0.0
        while end < text.length {
            let cost = cost(of: text.character(at: end), dotsAreFree: dotsAreFree)
            if seconds + cost > budget, end > offset { break }
            seconds += cost
            end += 1
        }
        let remaining = text.length - offset
        if end >= text.length { return remaining }

        let window = NSRange(location: offset, length: end - offset)
        // A clause break first — a comma, semicolon, colon or dash followed by
        // a space — because that is where a reader pauses anyway. PDF text is
        // hard-wrapped, so a line break in prose is just the edge of the page
        // column, and cutting there split sentences at arbitrary words.
        //
        // Then a line break, which IS the phrase boundary in the documents that
        // have no punctuation — bills, statements, addresses, lists, tables of
        // contents. A space is the fallback; a hard cut is the last resort for
        // text with neither (a long URL, CJK without spaces).
        var cut = NSNotFound
        if dotsAreFree, let clause = clauseBreak.matches(in: text as String, range: window).last {
            cut = clause.range.location + 1
        }
        if cut == NSNotFound || cut <= offset {
            cut = text.rangeOfCharacter(from: .newlines, options: .backwards, range: window).location
        }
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

    /// Punctuation a voice pauses at, followed by whitespace.
    private static let clauseBreak = try! NSRegularExpression(pattern: #"[,;:\u2013\u2014](?=\s)"#)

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
