//
//  PreparedAudioStore.swift
//  Mi Speaks
//
//  Rendered clips kept on purpose, rather than the render-ahead buffer's
//  scratch copies.
//
//  The buffer renders a window ahead of the playhead and evicts behind it,
//  which is right for listening but useless for a commute: rendering only
//  happens while the app is foreground, so whatever is buffered when the
//  screen locks is all the audio there will ever be. "Prepare for offline"
//  renders a whole document up front and keeps it, so the buffer can find it
//  already done.
//
//  Stored per speech and voice, and each clip is found by the exact TEXT it
//  speaks rather than by its position. A clip is only ever served for text
//  identical to what it was rendered from, so an edited passage is simply
//  re-rendered — and everything else survives.
//
//  It used to be addressed by position, under a key that also hashed the whole
//  document and carried a "split generation". Correct, but ruinous: changing
//  how text is divided into units, or editing one word, orphaned the ENTIRE
//  preparation — an hour of foreground rendering — with nothing on screen to
//  say so. An app update that touched sentence splitting would have done that
//  to every user. `migrateLegacy` carries those old preparations forward.
//

import Foundation

enum PreparedAudioStore {

    /// One clip's timings, stored next to the audio.
    struct Manifest: Codable, Equatable {
        struct Entry: Codable, Equatable {
            /// Where the unit sat when it was rendered. Informational only for
            /// entries that carry `text`; lookups go by text.
            let index: Int
            let duration: TimeInterval
            let words: [SpokenWord]
            /// The exact unit text this clip speaks. Nil only in manifests
            /// written before audio was addressed by text.
            var text: String? = nil
            /// The clip's filename in the preparation's directory. Nil means
            /// the pre-text layout, `<index>.wav`.
            var file: String? = nil
        }
        var textHash: String
        var voice: String
        var entries: [Entry]
    }

    static var root: URL {
        #if DEBUG
        if UITestMode.isActive { return UITestMode.preparedAudioDirectory }
        #endif
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PreparedAudio", isDirectory: true)
    }

    /// Short, stable, filename-safe key for a document + voice pairing.
    ///
    /// Deliberately NOT derived from the text or from how the text is split:
    /// see the file comment. Correctness comes from matching each clip's text.
    static func key(speechID: UUID, voice: String) -> String {
        "\(speechID.uuidString)-\(voice.replacingOccurrences(of: ",", with: "+"))"
    }

    /// The key for a document as it reads now, after carrying forward anything
    /// prepared for it under the older, position-addressed layout.
    static func key(speechID: UUID, voice: String, text: String) -> String {
        let key = key(speechID: speechID, voice: voice)
        migrateLegacy(into: key, voice: voice, text: text)
        return key
    }

    /// Cheap content hash. Not cryptographic — it only has to notice that the
    /// text changed, and `hashValue` is not stable across launches.
    static func hash(_ text: String) -> String {
        var accumulator: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            accumulator = (accumulator ^ UInt64(byte)) &* 0x1000_0000_01b3
        }
        return String(accumulator, radix: 36)
    }

    static func directory(for key: String) -> URL {
        root.appendingPathComponent(key, isDirectory: true)
    }

    /// The pre-text layout's filename. Kept for migration and its tests.
    static func clipURL(for key: String, index: Int) -> URL {
        directory(for: key).appendingPathComponent("\(index).wav")
    }

    /// Where the clip for a unit of text lives. Identical text shares a clip,
    /// which is correct — it is the same audio.
    static func clipURL(for key: String, text: String) -> URL {
        directory(for: key).appendingPathComponent("\(hash(text)).wav")
    }

    static func manifestURL(for key: String) -> URL {
        directory(for: key).appendingPathComponent("manifest.json")
    }

    static func manifest(for key: String) -> Manifest? {
        guard let data = try? Data(contentsOf: manifestURL(for: key)) else { return nil }
        return try? JSONDecoder().decode(Manifest.self, from: data)
    }

    /// Serialises every manifest write in the process.
    private static let writeLock = NSLock()

    /// Write `manifest`, keeping any entry already on disk that it doesn't
    /// mention and whose audio still exists.
    ///
    /// Two writers share a preparation — the preparer, holding its manifest in
    /// memory for the whole run, and the reader adopting passages it rendered
    /// (`adopt`) — so a plain overwrite would let each silently erase the
    /// other's work.
    static func save(_ manifest: Manifest, for key: String) throws {
        writeLock.lock(); defer { writeLock.unlock() }
        try prepare(key)
        var merged = manifest
        if let disk = self.manifest(for: key) {
            let mentioned = Set(manifest.entries.compactMap(\.text))
            let folder = directory(for: key)
            for entry in disk.entries {
                guard let text = entry.text, !mentioned.contains(text) else { continue }
                let file = folder.appendingPathComponent(entry.file ?? "\(entry.index).wav")
                if FileManager.default.fileExists(atPath: file.path) { merged.entries.append(entry) }
            }
        }
        try JSONEncoder().encode(merged).write(to: manifestURL(for: key), options: .atomic)
        invalidate(key)
    }

    /// Keep a passage the reader rendered while playing, for a document the
    /// user has chosen to prepare.
    ///
    /// Without this a hole in a preparation — a passage whose file was lost —
    /// stayed a hole until Prepare was run again, even though the reader had
    /// just generated exactly that audio to play it. Documents that were never
    /// prepared are left alone: listening is not an opt-in to storage.
    static func adopt(_ clip: RenderedClip, text: String, index: Int, for key: String) {
        guard let existing = manifest(for: key), !hasClip(for: key, text: text) else { return }
        let destination = clipURL(for: key, text: text)
        try? FileManager.default.removeItem(at: destination)
        guard (try? FileManager.default.copyItem(at: clip.url, to: destination)) != nil else { return }
        let entry = Manifest.Entry(
            index: index, duration: clip.duration, words: clip.words,
            text: text, file: destination.lastPathComponent
        )
        try? save(.init(textHash: existing.textHash, voice: existing.voice, entries: [entry]), for: key)
    }

    // MARK: - Lookup by text

    /// text → entry, per key. The buffer asks once per unit while a document
    /// plays, and decoding a thousand-entry manifest each time is wasteful.
    /// Cleared on every write, so a preparation running alongside playback is
    /// picked up as it saves.
    nonisolated(unsafe) private static var tables: [String: [String: Manifest.Entry]] = [:]
    private static let tablesLock = NSLock()

    private static func table(for key: String) -> [String: Manifest.Entry] {
        tablesLock.lock()
        if let cached = tables[key] { tablesLock.unlock(); return cached }
        tablesLock.unlock()
        // Only entries whose audio is actually on disk. A manifest can outlive
        // a file — the buffer used to delete prepared clips during playback —
        // and trusting it made "prepared" a lie: skips were allowed to
        // passages with no audio, and preparing again skipped them.
        var table: [String: Manifest.Entry] = [:]
        let folder = directory(for: key)
        for entry in manifest(for: key)?.entries ?? [] {
            guard let text = entry.text else { continue }
            let file = folder.appendingPathComponent(entry.file ?? "\(entry.index).wav")
            if FileManager.default.fileExists(atPath: file.path) { table[text] = entry }
        }
        tablesLock.lock(); tables[key] = table; tablesLock.unlock()
        return table
    }

    private static func invalidate(_ key: String? = nil) {
        tablesLock.lock(); defer { tablesLock.unlock() }
        if let key { tables[key] = nil } else { tables.removeAll() }
    }

    /// The prepared clip for this exact text, reported at `index` — the unit's
    /// position NOW, which need not be where it was when rendered. Usable only
    /// when both the audio and its timings are present.
    static func clip(for key: String, text: String, index: Int) -> RenderedClip? {
        guard let entry = table(for: key)[text] else { return nil }
        let url = directory(for: key)
            .appendingPathComponent(entry.file ?? "\(entry.index).wav")
        guard (try? url.checkResourceIsReachable()) == true else { return nil }
        return RenderedClip(
            sentenceIndex: index, url: url, duration: entry.duration, words: entry.words
        )
    }

    /// Whether this text already has prepared audio.
    static func hasClip(for key: String, text: String) -> Bool {
        table(for: key)[text] != nil
    }

    /// How many of `units` are prepared, for "Ready" and "Paused at N of M".
    static func preparedCount(for key: String, units: [String]) -> Int {
        let table = table(for: key)
        return units.reduce(0) { $0 + (table[$1] == nil ? 0 : 1) }
    }

    /// Raw entry count, for storage accounting.
    static func preparedCount(for key: String) -> Int {
        manifest(for: key)?.entries.count ?? 0
    }

    // MARK: - Migration

    /// Carry preparations made under the position-addressed layout into `key`.
    ///
    /// Those live in sibling directories named `<key>-<texthash>` (the first
    /// layout) or `<key>-<texthash>-s<N>` and record clips only BY INDEX, so
    /// the text each clip speaks has to be recovered by splitting the document
    /// the way that layout did. That is only sound when the document is
    /// byte-identical to the one prepared — the stored hash says so — and when
    /// the splitting can be reproduced:
    ///
    ///  - no suffix: sentence punctuation only, no length bound
    ///  - `s3`: the length bound that generation introduced, with dot leaders
    ///    still split at every dot
    ///  - `s2`: a 280-character bound that never shipped; not reproducible,
    ///    so left alone rather than guessed at
    ///
    /// Anything that can't be recovered safely stays on disk untouched. Moved
    /// clips are renamed to the text layout, and an emptied legacy directory
    /// is removed.
    static func migrateLegacy(into key: String, voice: String, text: String) {
        let prefix = key + "-"
        guard let siblings = try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil
        ) else { return }
        let legacy = siblings.filter { $0.lastPathComponent.hasPrefix(prefix) }
        guard !legacy.isEmpty else { return }

        let currentHash = hash(text)
        var target = manifest(for: key)
            ?? Manifest(textHash: currentHash, voice: voice, entries: [])
        var known = Set(target.entries.compactMap(\.text))
        var moved = false

        for directory in legacy {
            let parts = directory.lastPathComponent.dropFirst(prefix.count).split(separator: "-")
            let generation = parts.count > 1 ? Int(parts[1].dropFirst()) : 1
            guard let data = try? Data(contentsOf: directory.appendingPathComponent("manifest.json")),
                  let old = try? JSONDecoder().decode(Manifest.self, from: data),
                  old.textHash == currentHash
            else { continue }

            let units: [String]
            switch generation {
            case 1: units = SentenceParser.parse(text, boundingSpokenLength: false, joiningLeaders: false).map(\.text)
            case 3: units = SentenceParser.parse(text, joiningLeaders: false).map(\.text)
            default: continue
            }

            try? prepare(key)
            for entry in old.entries where entry.index < units.count {
                let unit = units[entry.index]
                let source = directory.appendingPathComponent(entry.file ?? "\(entry.index).wav")
                guard !known.contains(unit),
                      (try? source.checkResourceIsReachable()) == true
                else { continue }
                let destination = clipURL(for: key, text: unit)
                try? FileManager.default.removeItem(at: destination)
                guard (try? FileManager.default.moveItem(at: source, to: destination)) != nil
                else { continue }
                target.entries.append(.init(
                    index: entry.index, duration: entry.duration, words: entry.words,
                    text: unit, file: destination.lastPathComponent
                ))
                known.insert(unit)
                moved = true
            }
            try? FileManager.default.removeItem(at: directory)
        }

        if moved {
            target.textHash = currentHash
            try? save(target, for: key)
        }
    }

    static func prepare(_ key: String) throws {
        try FileManager.default.createDirectory(
            at: directory(for: key), withIntermediateDirectories: true
        )
        var url = root
        var values = URLResourceValues()
        // Re-creatable from the document, so it has no business in a backup.
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    static func remove(key: String) {
        try? FileManager.default.removeItem(at: directory(for: key))
        invalidate(key)
    }

    static func removeAll() {
        try? FileManager.default.removeItem(at: root)
        invalidate()
    }

    /// Drop preparations for speeches that no longer exist, and any stale
    /// voice/text pairing for ones that do.
    static func prune(keeping liveIDs: Set<UUID>) {
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil
        ) else { return }
        for directory in contents {
            let name = directory.lastPathComponent
            // "<uuid>-<voice>-<hash>"
            let uuidPart = String(name.prefix(36))
            guard let id = UUID(uuidString: uuidPart), liveIDs.contains(id) else {
                try? FileManager.default.removeItem(at: directory)
                continue
            }
        }
        invalidate()
    }

    // MARK: - Per document

    /// speechID → Studio voices with a preparation on disk.
    static func preparedVoices(in root: URL = PreparedAudioStore.root) -> [UUID: [String]] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        var result: [UUID: [String]] = [:]
        for name in names {
            // "<36-char uuid>-<voice>", commas in blends stored as "+".
            guard name.count > 37,
                  let id = UUID(uuidString: String(name.prefix(36))),
                  name[name.index(name.startIndex, offsetBy: 36)] == "-"
            else { continue }
            let voice = String(name.dropFirst(37)).replacingOccurrences(of: "+", with: ",")
            // Legacy layouts append "-<hash>"; only plain voice ids count.
            let parts = voice.split(separator: ",")
            guard !parts.isEmpty, StudioVoice.components(of: voice).count == parts.count else { continue }
            result[id, default: []].append(voice)
        }
        return result
    }

    /// How far one document is prepared in one voice.
    struct Summary: Equatable, Sendable {
        let voice: String
        let done: Int
        let total: Int
        let bytes: Int64

        var isComplete: Bool { total > 0 && done >= total }
        var voiceName: String {
            let name = StudioVoice.components(of: voice).map(\.displayName).joined(separator: " + ")
            return name.isEmpty ? voice : name
        }
    }

    /// Every preparation of a document, the most complete first, preferring
    /// `preferredVoice` among equals. Parses the text, so call it off the
    /// main thread.
    static func summaries(speechID: UUID, text: String, preferredVoice: String? = nil) -> [Summary] {
        guard let voices = preparedVoices()[speechID], !text.isEmpty else { return [] }
        let units = SentenceParser.parse(text).map(\.text)
        return voices.map { voice in
            let key = key(speechID: speechID, voice: voice, text: text)
            return Summary(
                voice: voice,
                done: preparedCount(for: key, units: units),
                total: units.count,
                bytes: bytes(in: directory(for: key))
            )
        }
        .filter { $0.done > 0 }
        .sorted { lhs, rhs in
            if lhs.isComplete != rhs.isComplete { return lhs.isComplete }
            if (lhs.voice == preferredVoice) != (rhs.voice == preferredVoice) { return lhs.voice == preferredVoice }
            return lhs.done > rhs.done
        }
    }

    /// Remove everything prepared for a document, in every voice.
    static func removeAll(for speechID: UUID) {
        for voice in preparedVoices()[speechID] ?? [] {
            remove(key: key(speechID: speechID, voice: voice))
        }
    }

    private static func bytes(in folder: URL) -> Int64 {
        guard let walker = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in walker {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    static var totalBytes: Int64 {
        guard let walker = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in walker {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
}
