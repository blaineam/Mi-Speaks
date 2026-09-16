//
//  PhonemeSupplement.swift
//  Mi Speaks
//
//  Pronunciations for words the neural voice engine's own G2P does not know.
//
//  Kokoro's bundled Misaki G2P has NO out-of-vocabulary fallback:
//  `Lexicon.callAsFunction` returns nil for an unknown word, the pipeline
//  substitutes the empty string, and the word is **deleted from the phoneme
//  sequence** — not mispronounced, simply never spoken. Measured across Pride
//  and Prejudice that is 2.03% of 127,228 words, and it is overwhelmingly the
//  words that matter most: Darcy 425×, Bennet 332×, Bingley 306×, Wickham
//  199×. "Mr. Darcy walked to Netherfield" synthesizes as "Mr. walked to."
//
//  This supplement is CMUdict (BSD-2-clause) converted into Kokoro's phoneme
//  inventory — all 126k entries, 77k of which Misaki lacks — plus two
//  derivation layers for words neither dictionary contains. Measured effect on
//  the same corpus:
//
//      Misaki alone           2.025%   every character name dropped
//      + this dictionary      0.437%
//      + inflection layer     0.384%
//      + compound layer       0.157%
//
//  It ships the WHOLE dictionary rather than only the words Misaki lacks. The
//  obvious saving was tried and reverted: the derivation layers resolve a word
//  by looking its PARTS up here, and those parts are usually ordinary words
//  Misaki does know — "Netherfield" needs "nether" + "field", "Bennets" needs
//  "Bennet". Trimming them left those layers unable to resolve the exact cases
//  they exist for. Duplicate entries are never consulted for a word the engine
//  already handled, because the caller only asks about its own G2P failures.
//
//  Regenerate with `docs/kokoro-spike/build-cmudict-supplement.py`.
//
//  **Never use this to decide *which* words need help.** Ask the engine's own
//  G2P and supplement only the words it actually failed on. A re-implemented
//  "is this word known" check mishandles Misaki's variant-dictionary entries
//  and over-annotates, which measurably *changes* the pronunciation of words
//  that were already fine — it replaced Misaki's flapped-T `wˈATᵻd` for
//  "waited" with a stiffer `wˈAtɪd`.
//

import Foundation
import os

private let supplementLog = Logger(
    subsystem: "com.blaineam.Mi-Speaks", category: "phonemes"
)

final class PhonemeSupplement {

    /// Where a pronunciation came from. Callers that care about quality can
    /// treat the derived cases as lower confidence than the dictionary.
    enum Source: Equatable {
        /// A direct CMUdict hit — as trustworthy as the engine's own lexicon.
        case dictionary
        /// Derived from a known stem plus an English suffix rule.
        case inflection(stem: String)
        /// Split into two known words. The weakest layer: English place names
        /// really are compounds ("Nether" + "field"), but so are plenty of
        /// false positives, which is why `allowCompounds` can turn it off.
        case compound(String, String)
    }

    struct Pronunciation: Equatable {
        let phonemes: String
        let source: Source
    }

    nonisolated(unsafe) static let shared = PhonemeSupplement()

    /// word → Kokoro phonemes. Lowercased keys; lookup handles casing.
    private let entries: [String: String]

    /// Why the dictionary is unusable, or nil when it loaded.
    ///
    /// This type used to fall back to an empty dictionary in silence, which is
    /// indistinguishable at every call site from "that word isn't covered" —
    /// so a packaging mistake or a truncated resource surfaced to the user as
    /// words quietly vanishing from a book, with nothing anywhere saying why.
    enum LoadFailure: Error, Equatable, CustomStringConvertible {
        case missingResource(String)
        case unreadable(String)
        case short(parsed: Int, minimum: Int)

        var description: String {
            switch self {
            case let .missingResource(name):
                return "phoneme supplement '\(name).tsv' is not in the bundle"
            case let .unreadable(name):
                return "phoneme supplement '\(name).tsv' could not be read"
            case let .short(parsed, minimum):
                return "phoneme supplement parsed \(parsed) entries, expected at least \(minimum) — the resource is truncated"
            }
        }
    }

    /// A load smaller than this is a truncated or wrong resource, not curation:
    /// the shipped dictionary is ~126k entries.
    static let minimumEntries = 100_000

    /// Non-nil when the dictionary did not load. Callers that care whether
    /// speech will be complete can check it; `prepare()` reports it.
    let loadFailure: LoadFailure?

    /// Loads the bundled supplement. `static let shared` makes this lazy and
    /// thread-safe, so nothing is parsed until the first lookup — call
    /// `prepare()` off the main thread if you want to control when.
    ///
    /// A failure is recorded, logged at error level and trapped in debug
    /// builds. It is deliberately NOT fatal in release: a reader mid-book is
    /// better served by degraded pronunciation than by a crash. The point is
    /// that it can no longer happen without leaving a trace.
    init(bundle: Bundle = .main, resource: String = "phoneme-supplement") {
        guard let url = bundle.url(forResource: resource, withExtension: "tsv") else {
            entries = [:]
            loadFailure = Self.report(.missingResource(resource))
            return
        }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            entries = [:]
            loadFailure = Self.report(.unreadable(resource))
            return
        }
        var parsed: [String: String] = [:]
        parsed.reserveCapacity(130_000)
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            // A malformed line is skipped rather than fatal — a bad resource
            // should degrade to "this word isn't covered", never a crash.
            guard let tab = line.firstIndex(of: "\t") else { continue }
            let word = line[line.startIndex..<tab]
            let phonemes = line[line.index(after: tab)...]
            guard !word.isEmpty, !phonemes.isEmpty else { continue }
            parsed[word.lowercased()] = String(phonemes)
        }
        entries = parsed
        loadFailure = parsed.count >= Self.minimumEntries
            ? nil
            : Self.report(.short(parsed: parsed.count, minimum: Self.minimumEntries))
    }

    /// Debug builds trap on a bad load, so a packaging regression cannot reach
    /// anyone unnoticed. The tests that exercise the failure path on purpose
    /// turn it off — without this they would trip the very trap they verify.
    nonisolated(unsafe) static var trapsOnLoadFailure = true

    /// Log it, trap it in debug, and hand it back to be stored.
    private static func report(_ failure: LoadFailure) -> LoadFailure {
        supplementLog.error("\(failure.description, privacy: .public)")
        if trapsOnLoadFailure { assertionFailure(failure.description) }
        return failure
    }

    /// Number of dictionary entries loaded. Zero means the resource is missing.
    var count: Int { entries.count }

    /// Force the resource to load now, so the first word of a book doesn't pay
    /// for it on the main thread. Returns the load failure, if there was one,
    /// so a caller can decide what to do about incomplete speech.
    @discardableResult
    static func prepare() -> LoadFailure? {
        shared.loadFailure
    }

    // MARK: - Lookup

    /// The best pronunciation this supplement can offer, or nil.
    ///
    /// Layers are tried in order of confidence, and the order matters: the
    /// inflection layer must run BEFORE compound splitting or "Bennets"
    /// resolves as "ben" + "nets" instead of "Bennet" + plural, and
    /// "pleasanter" as "plea" + "santer".
    func pronunciation(for word: String, allowCompounds: Bool = true) -> Pronunciation? {
        let cleaned = Self.normalize(word)
        guard !cleaned.isEmpty else { return nil }

        if let direct = entries[cleaned] {
            return Pronunciation(phonemes: direct, source: .dictionary)
        }
        if let inflected = inflection(of: cleaned) {
            return inflected
        }
        if allowCompounds, let compound = compound(of: cleaned) {
            return compound
        }

        // Last resort: try the word without its diacritics. CMUdict is ASCII,
        // so "café", "résumé", "Zoë" and every European name matched nothing
        // and the G2P DELETED them — silently, mid-sentence. Folding costs one
        // extra lookup and only ever runs for a word that already failed, so a
        // word spelled with accents cannot lose to one spelled without.
        let folded = cleaned.folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US"))
        if folded != cleaned {
            if let direct = entries[folded] {
                return Pronunciation(phonemes: direct, source: .dictionary)
            }
            if let inflected = inflection(of: folded) {
                return inflected
            }
            if allowCompounds, let compound = compound(of: folded) {
                return compound
            }
        }
        return nil
    }

    /// Rewrite `text` so every word in `unresolved` that this supplement knows
    /// carries an explicit pronunciation, using the `[word](/phonemes/)`
    /// override syntax Misaki's preprocessor understands. Words it cannot help
    /// with are left exactly as they were.
    func annotate(
        _ text: String,
        unresolved: Set<String>,
        allowCompounds: Bool = true
    ) -> String {
        guard !unresolved.isEmpty, !entries.isEmpty else { return text }
        let wanted = Set(unresolved.map(Self.normalize))
        var output = ""
        output.reserveCapacity(text.count + unresolved.count * 12)

        var index = text.startIndex
        while index < text.endIndex {
            guard Self.isWordCharacter(text[index]) else {
                output.append(text[index])
                index = text.index(after: index)
                continue
            }
            var end = index
            while end < text.endIndex, Self.isWordCharacter(text[end]) {
                end = text.index(after: end)
            }
            let word = String(text[index..<end])
            if Self.isImplicated(Self.normalize(word), by: wanted),
               let pronunciation = pronunciation(for: word, allowCompounds: allowCompounds) {
                output += "[\(word)](/\(pronunciation.phonemes)/)"
            } else {
                output += word
            }
            index = end
        }
        return output
    }

    /// Whether `key` is one of the words the caller could not resolve.
    ///
    /// Usually that is a plain membership test, but NLTagger hands some proper
    /// nouns back in PIECES — "O'Brien" arrives as "O'B" + "rien" — and the
    /// caller builds its unresolved set from those tokens. The pieces are never
    /// in the dictionary; the whole name is. So a word also counts as
    /// implicated when the unresolved fragments tile it exactly, which is how
    /// the supplement gets offered the name it actually knows.
    ///
    /// Requiring an exact tiling (rather than "contains a fragment") is what
    /// keeps an unrelated short fragment from annotating every word it happens
    /// to prefix.
    static func isImplicated(_ key: String, by wanted: Set<String>) -> Bool {
        if wanted.contains(key) { return true }
        guard !key.isEmpty else { return false }
        var rest = Substring(key)
        while !rest.isEmpty {
            let piece = wanted
                .filter { !$0.isEmpty && $0.count < key.count && rest.hasPrefix($0) }
                .max(by: { $0.count < $1.count })
            guard let piece else { return false }
            rest = rest.dropFirst(piece.count)
        }
        return true
    }

    // MARK: - Derivation layers

    /// Known stem + an English suffix, with the voicing rules that decide
    /// whether the ending is /s/ or /z/, /t/ or /d/. Getting those wrong is
    /// the difference between "Bennets" and "Bennetss".
    private func inflection(of word: String) -> Pronunciation? {
        for (suffix, replacement, kind) in Self.suffixRules {
            guard word.hasSuffix(suffix), word.count - suffix.count >= 3 else { continue }
            let root = String(word.dropLast(suffix.count)) + replacement
            for candidate in [root, root + "e"] {
                guard let stem = entries[candidate] else { continue }
                guard let phonemes = Self.apply(kind, to: stem) else { continue }
                return Pronunciation(phonemes: phonemes, source: .inflection(stem: candidate))
            }
        }
        return nil
    }

    /// Two known words joined. Only used as a last resort, and the second
    /// half's primary stress is demoted — a compound pronounced with two
    /// primary stresses sounds like two separate words being announced.
    private func compound(of word: String) -> Pronunciation? {
        guard word.count >= 6 else { return nil }
        let characters = Array(word)
        for split in 3...(characters.count - 3) {
            let left = String(characters[0..<split])
            let right = String(characters[split...])
            guard let leftPhonemes = entries[left], let rightPhonemes = entries[right] else {
                continue
            }
            let joined = leftPhonemes + Self.demoteStress(rightPhonemes)
            return Pronunciation(phonemes: joined, source: .compound(left, right))
        }
        return nil
    }

    // MARK: - Phonology

    private enum SuffixKind {
        case plural     // -s / -es / -ies
        case past       // -ed / -ied
        case bare       // -ly, -like, -ness, -ment: no voicing agreement needed
    }

    /// Ordered longest-first so "-ies" is tried before "-s".
    private static let suffixRules: [(String, String, SuffixKind)] = [
        ("ied", "y", .past),
        ("ies", "y", .plural),
        ("ing", "", .bare),
        ("ness", "", .bare),
        ("ment", "", .bare),
        ("like", "", .bare),
        ("ly", "", .bare),
        ("ed", "", .past),
        ("es", "", .plural),
        ("s", "", .plural),
    ]

    /// Voiceless consonants that take /s/ and /t/.
    private static let voiceless = Set("ptkfθ")
    /// Sibilants, which need an epenthetic vowel before the plural.
    private static let sibilants = Set("sz ʃʒʧʤ".filter { !$0.isWhitespace })

    private static func apply(_ kind: SuffixKind, to stem: String) -> String? {
        guard let last = stem.last else { return nil }
        switch kind {
        case .plural:
            if sibilants.contains(last) { return stem + "ᵻz" }
            if voiceless.contains(last) { return stem + "s" }
            return stem + "z"
        case .past:
            if last == "t" || last == "d" { return stem + "ᵻd" }
            if voiceless.contains(last) || "ʃʧ".contains(last) { return stem + "t" }
            return stem + "d"
        case .bare:
            // Only meaningful when the suffix itself is a known word-part;
            // handled by the caller finding the stem, so nothing to append.
            return nil
        }
    }

    /// Keep the first primary stress, demote any later one to secondary.
    private static func demoteStress(_ phonemes: String) -> String {
        String(phonemes.map { $0 == "ˈ" ? "ˌ" : $0 })
    }

    // MARK: - Text

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character == "'" || character == "\u{2019}"
    }

    /// Lookup key: lowercased, curly apostrophes normalised, and stripped of
    /// anything that isn't a letter or apostrophe at either end — the audit
    /// turned up entries like "Allen." where punctuation rode along.
    static func normalize(_ word: String) -> String {
        var value = word.replacingOccurrences(of: "\u{2019}", with: "'").lowercased()
        while let first = value.first, !first.isLetter, first != "'" {
            value.removeFirst()
        }
        while let last = value.last, !last.isLetter, last != "'" {
            value.removeLast()
        }
        return value
    }
}
