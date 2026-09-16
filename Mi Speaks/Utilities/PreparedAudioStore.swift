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
//  Keyed by speech AND voice AND text: changing any of those invalidates the
//  audio, and serving a clip rendered from text the user has since edited
//  would be worse than re-rendering it.
//

import Foundation

enum PreparedAudioStore {

    /// One clip's timings, stored next to the audio.
    struct Manifest: Codable, Equatable {
        struct Entry: Codable, Equatable {
            let index: Int
            let duration: TimeInterval
            let words: [SpokenWord]
        }
        var textHash: String
        var voice: String
        var entries: [Entry]
    }

    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PreparedAudio", isDirectory: true)
    }

    /// Short, stable, filename-safe key for a document + voice pairing.
    /// Bumped whenever sentence splitting changes.
    ///
    /// A manifest records clips BY SENTENCE INDEX, and the key only hashed the
    /// text — so changing how text is divided would leave old entries mapping
    /// index 5 to a different sentence entirely, and prepared audio would play
    /// the wrong words with nothing amiss. Old manifests simply stop matching.
    private static let splitGeneration = 3

    static func key(speechID: UUID, voice: String, text: String) -> String {
        let voiceKey = voice.replacingOccurrences(of: ",", with: "+")
        return "\(speechID.uuidString)-\(voiceKey)-\(hash(text))-s\(splitGeneration)"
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

    static func clipURL(for key: String, index: Int) -> URL {
        directory(for: key).appendingPathComponent("\(index).wav")
    }

    static func manifestURL(for key: String) -> URL {
        directory(for: key).appendingPathComponent("manifest.json")
    }

    static func manifest(for key: String) -> Manifest? {
        guard let data = try? Data(contentsOf: manifestURL(for: key)) else { return nil }
        return try? JSONDecoder().decode(Manifest.self, from: data)
    }

    static func save(_ manifest: Manifest, for key: String) throws {
        try prepare(key)
        try JSONEncoder().encode(manifest).write(to: manifestURL(for: key), options: .atomic)
    }

    /// A clip is usable only when both the audio and its timings are present.
    static func clip(for key: String, index: Int, manifest: Manifest) -> RenderedClip? {
        guard let entry = manifest.entries.first(where: { $0.index == index }) else { return nil }
        let url = clipURL(for: key, index: index)
        guard (try? url.checkResourceIsReachable()) == true else { return nil }
        return RenderedClip(
            sentenceIndex: index, url: url, duration: entry.duration, words: entry.words
        )
    }

    /// How complete a preparation is, for a progress label.
    static func preparedCount(for key: String) -> Int {
        manifest(for: key)?.entries.count ?? 0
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
    }

    static func removeAll() {
        try? FileManager.default.removeItem(at: root)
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
