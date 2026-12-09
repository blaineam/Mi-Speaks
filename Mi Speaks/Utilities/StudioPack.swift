//
//  StudioPack.swift
//  Mi Speaks (iOS + watchOS)
//
//  Prepared Studio audio, carried from the phone to the watch.
//
//  The watch can't run the Studio engine — a 310 MB model and a GPU it doesn't
//  have — so it can only speak a Studio voice by playing audio the phone has
//  already made. A document the user prepared on iPhone is packed into ONE
//  file (a WatchConnectivity transfer is one file) and unpacked on the watch,
//  where each clip is found by the exact passage text it speaks — the same
//  addressing the phone's PreparedAudioStore uses, so both sides agree on a
//  passage without agreeing on its position.
//
//  Layout: "MSPK1\n", a little-endian UInt32 header length, the JSON header,
//  then every clip's bytes back to back. Offsets in the header are relative to
//  the end of the header.
//

import Foundation

enum StudioPack {

    static let magic = Data("MSPK1\n".utf8)

    /// WatchConnectivity keys, shared by the phone's sender and the watch's
    /// receiver.
    enum Transfer {
        /// File-transfer metadata.
        static let kind = "kind"
        static let studioPack = "studioPack"
        static let speechID = "speechID"
        static let fingerprint = "fingerprint"
        /// The watch's application context: what it holds.
        static let held = "studioPacksHeld"
        static let evicted = "studioPacksEvicted"
        static let reportedAt = "studioPacksReportedAt"
        /// speechID → voice name / bytes, for the phone's status.
        static let voices = "studioPacksVoices"
        static let bytes = "studioPacksBytes"
        /// User info from the phone: delete one document's pack, or all.
        static let remove = "removeStudioPack"
        static let removeAll = "removeAllStudioPacks"
    }
    static let fileExtension = "mspk"

    /// A word and when it starts, relative to its clip. The range is in UTF-16
    /// units of the passage text, as the phone recorded it.
    struct Word: Codable, Equatable {
        let location: Int
        let length: Int
        let start: TimeInterval

        var range: NSRange { NSRange(location: location, length: length) }
    }

    struct Clip: Codable, Equatable {
        let text: String
        let duration: TimeInterval
        let words: [Word]
        var offset: Int = 0
        var length: Int = 0
    }

    struct Header: Codable, Equatable {
        let speechID: UUID
        /// The Studio voice id, e.g. "af_heart" or a blend "af_heart,am_michael".
        let voice: String
        /// What the watch shows, e.g. "Heart".
        let voiceName: String
        /// Identifies this exact set of clips, so an unchanged preparation is
        /// never sent twice.
        let fingerprint: String
        var clips: [Clip]
    }

    /// One clip to pack: its timings, and the encoded audio on disk.
    struct Source {
        let text: String
        let duration: TimeInterval
        let words: [Word]
        let audio: URL
    }

    enum PackError: Error, Equatable {
        case notAPack
        case truncated
    }

    /// A stable name for a set of clips in a voice. Order-independent, so the
    /// same preparation read back in a different order is still "the same".
    static func fingerprint(voice: String, clips: [(text: String, duration: TimeInterval)]) -> String {
        var accumulator: UInt64 = 0xcbf2_9ce4_8422_2325
        func mix(_ string: String) {
            for byte in string.utf8 {
                accumulator = (accumulator ^ UInt64(byte)) &* 0x1000_0000_01b3
            }
            accumulator = (accumulator ^ 0x1f) &* 0x1000_0000_01b3
        }
        mix(voice)
        for clip in clips.sorted(by: { $0.text < $1.text }) {
            mix(clip.text)
            mix(String(Int((clip.duration * 1000).rounded())))
        }
        return String(accumulator, radix: 36)
    }

    /// Write a pack for `sources` to `url`, replacing anything there.
    @discardableResult
    static func write(
        speechID: UUID, voice: String, voiceName: String,
        sources: [Source], to url: URL
    ) throws -> Header {
        var offset = 0
        var clips: [Clip] = []
        for source in sources {
            let size = try source.audio.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            clips.append(Clip(
                text: source.text, duration: source.duration, words: source.words,
                offset: offset, length: size
            ))
            offset += size
        }
        let header = Header(
            speechID: speechID, voice: voice, voiceName: voiceName,
            fingerprint: fingerprint(voice: voice, clips: sources.map { ($0.text, $0.duration) }),
            clips: clips
        )
        let json = try JSONEncoder().encode(header)

        try? FileManager.default.removeItem(at: url)
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        var length = UInt32(json.count).littleEndian
        try handle.write(contentsOf: magic)
        try handle.write(contentsOf: Data(bytes: &length, count: 4))
        try handle.write(contentsOf: json)
        for (source, clip) in zip(sources, clips) {
            let bytes = try Data(contentsOf: source.audio)
            // A file that changed size between measuring and reading would
            // shift every clip after it.
            guard bytes.count == clip.length else { throw PackError.truncated }
            try handle.write(contentsOf: bytes)
        }
        return header
    }

    /// The header, and where the clip bytes begin.
    static func readHeader(from handle: FileHandle) throws -> (header: Header, bodyStart: UInt64) {
        try handle.seek(toOffset: 0)
        guard let prefix = try handle.read(upToCount: magic.count + 4),
              prefix.count == magic.count + 4
        else { throw PackError.truncated }
        guard prefix.prefix(magic.count) == magic else { throw PackError.notAPack }
        let length = prefix.suffix(4).enumerated().reduce(UInt32(0)) { sum, element in
            sum | (UInt32(element.element) << (8 * UInt32(element.offset)))
        }
        // The length is read from the file; a corrupt or hostile pack must not
        // be able to ask for gigabytes of header.
        guard length <= 16 * 1024 * 1024 else { throw PackError.truncated }
        guard let json = try handle.read(upToCount: Int(length)), json.count == Int(length) else {
            throw PackError.truncated
        }
        let header = try JSONDecoder().decode(Header.self, from: json)
        return (header, UInt64(magic.count + 4) + UInt64(length))
    }

    /// Refuse a header whose clips do not lie wholly inside the file body.
    static func validate(_ header: Header, bodyStart: UInt64, fileEnd: UInt64) throws {
        guard fileEnd >= bodyStart else { throw PackError.truncated }
        let bodySize = fileEnd - bodyStart
        for clip in header.clips {
            guard clip.offset >= 0, clip.length >= 0,
                  UInt64(clip.offset) <= bodySize,
                  UInt64(clip.length) <= bodySize - UInt64(clip.offset)
            else { throw PackError.truncated }
        }
    }

    static func readHeader(from url: URL) throws -> Header {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try readHeader(from: handle).header
    }
}

/// The watch's copy of every document it has been sent, one folder per speech.
///
/// Compiled into the iOS app too, where it is only exercised by tests.
final class StudioPackLibrary: @unchecked Sendable {

    struct StoredClip: Codable, Equatable {
        let text: String
        let duration: TimeInterval
        let words: [StudioPack.Word]
        let file: String
    }

    struct Stored: Codable, Equatable {
        let speechID: UUID
        let voice: String
        let voiceName: String
        let fingerprint: String
        let clips: [StoredClip]
        let bytes: Int
        var lastUsed: Date
    }

    /// What playback needs for one passage.
    struct Match: Equatable {
        let url: URL
        let duration: TimeInterval
        let words: [StudioPack.Word]
        let voiceName: String
    }

    static let shared = StudioPackLibrary()

    /// Beyond this, the least recently played documents are dropped.
    static let defaultBudget = 500 * 1024 * 1024

    static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StudioPacks", isDirectory: true)
    }

    let root: URL
    let budget: Int
    private let lock = NSLock()
    /// speechID → (text → clip), built on first use.
    private var tables: [UUID: (stored: Stored, byText: [String: StoredClip])] = [:]
    private var loadedAll = false

    init(root: URL = StudioPackLibrary.defaultRoot, budget: Int = StudioPackLibrary.defaultBudget) {
        self.root = root
        self.budget = budget
    }

    private func folder(for id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private func indexURL(for id: UUID) -> URL {
        folder(for: id).appendingPathComponent("index.json")
    }

    // MARK: Installing

    /// Unpack the pack at `url`, replacing whatever was held for its speech.
    /// The pack file itself is left for the caller to delete.
    @discardableResult
    func install(packAt url: URL) throws -> Stored {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let (header, bodyStart) = try StudioPack.readHeader(from: handle)
        // Offsets and lengths come from the file: a negative one traps in the
        // UInt64 conversion below and a huge one asks the reader for a buffer
        // of that size. Every clip must lie inside the bytes actually present.
        let fileEnd = try handle.seekToEnd()
        try StudioPack.validate(header, bodyStart: bodyStart, fileEnd: fileEnd)

        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        // Unpack beside the live folder and swap, so a document that is
        // playing never sees half a pack.
        let staging = root.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        var clips: [StoredClip] = []
        var bytes = 0
        for (index, clip) in header.clips.enumerated() {
            try handle.seek(toOffset: bodyStart + UInt64(clip.offset))
            guard let data = try handle.read(upToCount: clip.length), data.count == clip.length else {
                throw StudioPack.PackError.truncated
            }
            let name = "\(index).caf"
            try data.write(to: staging.appendingPathComponent(name))
            clips.append(StoredClip(text: clip.text, duration: clip.duration, words: clip.words, file: name))
            bytes += data.count
        }
        let stored = Stored(
            speechID: header.speechID, voice: header.voice, voiceName: header.voiceName,
            fingerprint: header.fingerprint, clips: clips, bytes: bytes, lastUsed: Date()
        )
        try JSONEncoder().encode(stored).write(to: staging.appendingPathComponent("index.json"))

        lock.lock(); defer { lock.unlock() }
        let destination = folder(for: header.speechID)
        try? fm.removeItem(at: destination)
        try fm.moveItem(at: staging, to: destination)
        tables[header.speechID] = (stored, Self.byText(stored))
        return stored
    }

    // MARK: Lookup

    /// Audio for this exact passage of this speech, if the phone sent it.
    func clip(speechID: UUID, text: String) -> Match? {
        lock.lock(); defer { lock.unlock() }
        guard let entry = loadLocked(speechID), let clip = entry.byText[text] else { return nil }
        let url = folder(for: speechID).appendingPathComponent(clip.file)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return Match(url: url, duration: clip.duration, words: clip.words, voiceName: entry.stored.voiceName)
    }

    /// The Studio voice held for a speech, for the player's label.
    func voiceName(for speechID: UUID) -> String? {
        lock.lock(); defer { lock.unlock() }
        return loadLocked(speechID)?.stored.voiceName
    }

    /// Record that a document was played, so pruning keeps it.
    func markUsed(_ speechID: UUID, at date: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        guard var entry = loadLocked(speechID) else { return }
        entry.stored.lastUsed = date
        tables[speechID] = entry
        try? JSONEncoder().encode(entry.stored).write(to: indexURL(for: speechID), options: .atomic)
    }

    /// Every document held, by fingerprint — what the watch reports back.
    func held() -> [UUID: String] {
        lock.lock(); defer { lock.unlock() }
        loadAllLocked()
        return tables.mapValues { $0.stored.fingerprint }
    }

    /// What the watch reports about each document it holds.
    func details() -> [UUID: (fingerprint: String, voiceName: String, bytes: Int)] {
        lock.lock(); defer { lock.unlock() }
        loadAllLocked()
        return tables.mapValues { ($0.stored.fingerprint, $0.stored.voiceName, $0.stored.bytes) }
    }

    // MARK: Removal

    /// Remove a document's audio; returns its fingerprint if it was held.
    @discardableResult
    func remove(_ speechID: UUID) -> String? {
        lock.lock(); defer { lock.unlock() }
        let fingerprint = loadLocked(speechID)?.stored.fingerprint
        tables[speechID] = nil
        try? FileManager.default.removeItem(at: folder(for: speechID))
        return fingerprint
    }

    /// Drop documents that no longer exist, then the least recently played
    /// until the rest fit the budget. Returns the fingerprints dropped for
    /// space, so the phone knows not to send them straight back.
    @discardableResult
    func prune(keeping liveIDs: Set<UUID>?) -> [String] {
        lock.lock(); defer { lock.unlock() }
        loadAllLocked()
        if let liveIDs {
            for id in tables.keys where !liveIDs.contains(id) {
                tables[id] = nil
                try? FileManager.default.removeItem(at: folder(for: id))
            }
        }
        var evicted: [String] = []
        var total = tables.values.reduce(0) { $0 + $1.stored.bytes }
        // Keep the most recently used document even if it alone is over.
        let oldestFirst = tables.values.map { $0.stored }.sorted { $0.lastUsed < $1.lastUsed }
        for stored in oldestFirst.dropLast() where total > budget {
            tables[stored.speechID] = nil
            try? FileManager.default.removeItem(at: folder(for: stored.speechID))
            total -= stored.bytes
            evicted.append(stored.fingerprint)
        }
        return evicted
    }

    // MARK: Internals (lock held)

    private static func byText(_ stored: Stored) -> [String: StoredClip] {
        Dictionary(stored.clips.map { ($0.text, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func loadLocked(_ id: UUID) -> (stored: Stored, byText: [String: StoredClip])? {
        if let cached = tables[id] { return cached }
        guard !loadedAll,
              let data = try? Data(contentsOf: indexURL(for: id)),
              let stored = try? JSONDecoder().decode(Stored.self, from: data)
        else { return nil }
        let entry = (stored, Self.byText(stored))
        tables[id] = entry
        return entry
    }

    private func loadAllLocked() {
        guard !loadedAll else { return }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        for name in names {
            guard let id = UUID(uuidString: name) else { continue }
            _ = loadLocked(id)
        }
        loadedAll = true
    }
}
