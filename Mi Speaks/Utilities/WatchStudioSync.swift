//
//  WatchStudioSync.swift
//  Mi Speaks
//
//  Sends every fully prepared Studio document to the Apple Watch, so the watch
//  reads it in the same voice.
//
//  Prepared clips are 24 kHz WAV, about 2.9 MB a minute; they are re-encoded
//  as AAC (about a twelfth of that) and packed into one file per document
//  (`StudioPack`). A pack is sent when a preparation completes, and again at
//  launch for any complete preparation the watch doesn't hold — which covers
//  documents prepared before this existed, a watch paired later, and a watch
//  that lost its copy.
//
//  The watch reports what it holds through the application context, which is
//  the source of truth; the local "sent" record only stops the phone repeating
//  a transfer before the watch has had a chance to report.
//

import AudioToolbox
import AVFoundation
import Foundation
import WatchConnectivity

final class WatchStudioSync: NSObject, @unchecked Sendable {

    static let shared = WatchStudioSync()

    typealias Keys = StudioPack.Transfer

    /// What the phone last handed to WatchConnectivity for a speech.
    struct SentRecord: Codable, Equatable {
        let fingerprint: String
        let at: Date
    }

    /// What the watch last said it holds.
    struct WatchReport: Equatable {
        let held: [UUID: String]
        let evicted: Set<String>
        let at: Date

        init(held: [UUID: String], evicted: Set<String>, at: Date) {
            self.held = held
            self.evicted = evicted
            self.at = at
        }

        init?(context: [String: Any]) {
            guard let held = context[Keys.held] as? [String: String],
                  let at = context[Keys.reportedAt] as? Double
            else { return nil }
            self.held = Dictionary(
                held.compactMap { key, value in UUID(uuidString: key).map { ($0, value) } },
                uniquingKeysWith: { first, _ in first }
            )
            self.evicted = Set(context[Keys.evicted] as? [String] ?? [])
            self.at = Date(timeIntervalSince1970: at)
        }
    }

    /// Whether a document should be (re)sent.
    ///
    /// Not if the watch already holds exactly this, or dropped it for space
    /// (it would only drop it again). Not if it was just sent and the watch
    /// hasn't reported since. Otherwise yes — including when the watch reports,
    /// well after the send, that it doesn't have it.
    static func needsSending(
        speechID: UUID, fingerprint: String, sent: SentRecord?, watch: WatchReport?
    ) -> Bool {
        if let watch {
            if watch.held[speechID] == fingerprint || watch.evicted.contains(fingerprint) {
                return false
            }
        }
        guard let sent, sent.fingerprint == fingerprint else { return true }
        // Clocks differ between devices; only a report clearly after the send
        // proves the transfer was lost.
        guard let watch else { return false }
        return watch.at > sent.at.addingTimeInterval(60)
    }

    private let queue = DispatchQueue(label: "com.blaineam.MiSpeaks.WatchStudioSync", qos: .utility)
    private let defaults = UserDefaults.standard
    private static let sentKey = "MiSpeaks.WatchStudioSync.sent"
    /// Where packs wait until their transfer finishes.
    private static var outbox: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("StudioPackOutbox", isDirectory: true)
    }

    /// Documents to consider on activation and when the watch reports in.
    private var documents: (@Sendable () -> [(id: UUID, text: String)])?
    /// Speeches being packed right now, so two triggers don't do it twice.
    private var inProgress: Set<UUID> = []

    private var session: WCSession? {
        WCSession.isSupported() ? WCSession.default : nil
    }

    /// Start the session. `documents` is read off the main thread.
    func activate(documents: @escaping @Sendable () -> [(id: UUID, text: String)]) {
        // Nothing to talk to from the unit-test host.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              let session
        else { return }
        queue.async {
            self.documents = documents
            self.clearOutbox()
        }
        session.delegate = self
        session.activate()
    }

    /// A document is fully prepared in `voice`; send it if the watch needs it.
    func documentPrepared(speechID: UUID, text: String, voice: String) {
        queue.async { self.consider(speechID: speechID, text: text, voice: voice) }
    }

    // MARK: - Deciding

    private var canSend: Bool {
        guard let session, session.activationState == .activated else { return false }
        return session.isPaired && session.isWatchAppInstalled
    }

    private var sentRecords: [String: SentRecord] {
        get {
            guard let data = defaults.data(forKey: Self.sentKey) else { return [:] }
            return (try? JSONDecoder().decode([String: SentRecord].self, from: data)) ?? [:]
        }
        set {
            defaults.set(try? JSONEncoder().encode(newValue), forKey: Self.sentKey)
        }
    }

    private var watchReport: WatchReport? {
        session.flatMap { WatchReport(context: $0.receivedApplicationContext) }
    }

    /// Sweep every document for complete preparations the watch lacks.
    private func sweep() {
        guard canSend, let documents = documents?() else { return }
        let prepared = Self.preparedVoices()
        let selected = defaults.string(forKey: SpeakEasy.selectedVoiceDefaultsKey)
        for document in documents {
            guard var voices = prepared[document.id], !voices.isEmpty else { continue }
            // The voice the user reads in now goes first.
            voices.sort { ($0 == selected ? 0 : 1) < ($1 == selected ? 0 : 1) }
            for voice in voices where isComplete(speechID: document.id, text: document.text, voice: voice) {
                consider(speechID: document.id, text: document.text, voice: voice)
                break
            }
        }
    }

    private func isComplete(speechID: UUID, text: String, voice: String) -> Bool {
        let units = SentenceParser.parse(text).map(\.text)
        let (done, total) = DocumentPreparer.coverage(
            speechID: speechID, voice: voice, text: text, units: units
        )
        return total > 0 && done >= total
    }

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

    private func consider(speechID: UUID, text: String, voice: String) {
        guard canSend, StudioVoice.isStudioVoice(voice), !inProgress.contains(speechID) else { return }
        let units = SentenceParser.parse(text).map(\.text)
        let key = PreparedAudioStore.key(speechID: speechID, voice: voice, text: text)
        var seen = Set<String>()
        var clips: [RenderedClip] = []
        var texts: [String] = []
        for (index, unit) in units.enumerated() where seen.insert(unit).inserted {
            // Only a whole document is worth the watch's space: a gap would
            // switch voice mid-read.
            guard let clip = PreparedAudioStore.clip(for: key, text: unit, index: index) else { return }
            clips.append(clip)
            texts.append(unit)
        }
        guard !clips.isEmpty else { return }
        let fingerprint = StudioPack.fingerprint(
            voice: voice, clips: zip(texts, clips).map { ($0, $1.duration) }
        )
        guard Self.needsSending(
            speechID: speechID, fingerprint: fingerprint,
            sent: sentRecords[speechID.uuidString], watch: watchReport
        ) else { return }
        if let session, session.outstandingFileTransfers.contains(where: {
            $0.file.metadata?[Keys.speechID] as? String == speechID.uuidString
                && $0.file.metadata?[Keys.fingerprint] as? String == fingerprint
        }) { return }

        inProgress.insert(speechID)
        defer { inProgress.remove(speechID) }
        do {
            let url = try buildPack(
                speechID: speechID, voice: voice, fingerprint: fingerprint,
                texts: texts, clips: clips
            )
            send(url, speechID: speechID, fingerprint: fingerprint)
        } catch {
            miSpeaksWatchSyncLog("pack failed for \(speechID): \(error)")
        }
    }

    // MARK: - Packing

    private func buildPack(
        speechID: UUID, voice: String, fingerprint: String,
        texts: [String], clips: [RenderedClip]
    ) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: Self.outbox, withIntermediateDirectories: true)
        let work = Self.outbox.appendingPathComponent("work-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        var sources: [StudioPack.Source] = []
        for (index, (text, clip)) in zip(texts, clips).enumerated() {
            let encoded = work.appendingPathComponent("\(index).caf")
            try Self.encodeAAC(from: clip.url, to: encoded)
            sources.append(.init(
                text: text, duration: clip.duration,
                words: clip.words.map { .init(location: $0.location, length: $0.length, start: $0.start) },
                audio: encoded
            ))
        }
        let name = StudioVoice.components(of: voice).map(\.displayName).joined(separator: " + ")
        let pack = Self.outbox.appendingPathComponent(
            "\(speechID.uuidString)-\(fingerprint).\(StudioPack.fileExtension)"
        )
        let header = try StudioPack.write(
            speechID: speechID, voice: voice, voiceName: name.isEmpty ? voice : name,
            sources: sources, to: pack
        )
        assert(header.fingerprint == fingerprint)
        return pack
    }

    /// Re-encode a clip as AAC in a CAF at its own sample rate.
    ///
    /// CAF rather than M4A: both carry the encoder delay, so the clip keeps its
    /// exact length (word timings depend on it), but an M4A adds ~30 KB of
    /// boxes and padding to every clip, and a document is thousands of clips.
    /// The CAF's own padding ("free" chunk) is removed after writing.
    ///
    /// ExtAudioFile rather than AVAudioFile, which has no way to set the
    /// encoder's bit rate.
    static func encodeAAC(from source: URL, to destination: URL, bitRate: UInt32 = 32_000) throws {
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        var output = AudioStreamBasicDescription(
            mSampleRate: format.sampleRate, mFormatID: kAudioFormatMPEG4AAC, mFormatFlags: 0,
            mBytesPerPacket: 0, mFramesPerPacket: 1024, mBytesPerFrame: 0,
            mChannelsPerFrame: format.channelCount, mBitsPerChannel: 0, mReserved: 0
        )
        func check(_ status: OSStatus) throws {
            guard status == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        }
        var file: ExtAudioFileRef?
        try check(ExtAudioFileCreateWithURL(
            destination as CFURL, kAudioFileCAFType, &output, nil,
            AudioFileFlags.eraseFile.rawValue, &file
        ))
        guard let file else { throw CocoaError(.fileWriteUnknown) }
        do {
            defer { ExtAudioFileDispose(file) }
            var client = format.streamDescription.pointee
            try check(ExtAudioFileSetProperty(
                file, kExtAudioFileProperty_ClientDataFormat,
                UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &client
            ))
            var converter: AudioConverterRef?
            var size = UInt32(MemoryLayout<AudioConverterRef?>.size)
            try check(ExtAudioFileGetProperty(file, kExtAudioFileProperty_AudioConverter, &size, &converter))
            if let converter {
                var rate = bitRate
                // Best effort: an unsupported rate leaves the encoder's default.
                if AudioConverterSetProperty(
                    converter, kAudioConverterEncodeBitRate, UInt32(MemoryLayout<UInt32>.size), &rate
                ) == noErr {
                    // A NULL config tells ExtAudioFile to rebuild its
                    // converter with the new rate.
                    var config: OpaquePointer? = nil
                    try check(ExtAudioFileSetProperty(
                        file, kExtAudioFileProperty_ConverterConfig,
                        UInt32(MemoryLayout<OpaquePointer?>.size), &config
                    ))
                }
            }
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_384) else {
                throw CocoaError(.fileReadUnknown)
            }
            while input.framePosition < input.length {
                try input.read(into: buffer)
                if buffer.frameLength == 0 { break }
                try check(ExtAudioFileWrite(file, buffer.frameLength, buffer.audioBufferList))
            }
        }
        try removeFreeChunks(from: destination)
    }

    /// Drop a CAF's "free" chunks — reserved space for editing in place, which
    /// these files never need.
    static func removeFreeChunks(from url: URL) throws {
        let data = try Data(contentsOf: url)
        guard data.count >= 8, data.prefix(4) == Data("caff".utf8) else { return }
        var output = Data(data.prefix(8))
        var index = 8
        var removed = false
        while index + 12 <= data.count {
            let type = data.subdata(in: index..<(index + 4))
            let size = data.subdata(in: (index + 4)..<(index + 12)).reduce(Int64(0)) { $0 << 8 | Int64($1) }
            // -1 marks a final data chunk that runs to the end of the file.
            let end = size < 0 ? data.count : min(data.count, index + 12 + Int(size))
            if type == Data("free".utf8) {
                removed = true
            } else {
                output.append(data.subdata(in: index..<end))
            }
            index = end
        }
        if removed { try output.write(to: url, options: .atomic) }
    }

    /// Remove packs left by a run that ended before their transfer did.
    private func clearOutbox() {
        guard let session else { return }
        let queued = Set(session.outstandingFileTransfers.map { $0.file.fileURL.lastPathComponent })
        let names = (try? FileManager.default.contentsOfDirectory(atPath: Self.outbox.path)) ?? []
        for name in names where !queued.contains(name) {
            try? FileManager.default.removeItem(at: Self.outbox.appendingPathComponent(name))
        }
    }

    // MARK: - Sending

    private func send(_ pack: URL, speechID: UUID, fingerprint: String) {
        guard let session else { return }
        // A newer pack for the same document supersedes one still queued.
        for transfer in session.outstandingFileTransfers
        where transfer.file.metadata?[Keys.speechID] as? String == speechID.uuidString {
            transfer.cancel()
            try? FileManager.default.removeItem(at: transfer.file.fileURL)
        }
        session.transferFile(pack, metadata: [
            Keys.kind: Keys.studioPack,
            Keys.speechID: speechID.uuidString,
            Keys.fingerprint: fingerprint,
        ])
        miSpeaksWatchSyncLog("sending \(speechID) \(fingerprint)")
    }
}

extension WatchStudioSync: WCSessionDelegate {

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        guard activationState == .activated else { return }
        queue.async { self.sweep() }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        // Switching watches: activate again for the new one.
        session.activate()
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        queue.async { self.sweep() }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        queue.async { self.sweep() }
    }

    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        let metadata = fileTransfer.file.metadata
        let url = fileTransfer.file.fileURL
        guard metadata?[Keys.kind] as? String == Keys.studioPack,
              let id = metadata?[Keys.speechID] as? String,
              let fingerprint = metadata?[Keys.fingerprint] as? String
        else { return }
        let failure = error.map { String(describing: $0) }
        queue.async {
            try? FileManager.default.removeItem(at: url)
            if let failure {
                miSpeaksWatchSyncLog("transfer failed for \(id): \(failure)")
                return
            }
            var records = self.sentRecords
            records[id] = SentRecord(fingerprint: fingerprint, at: Date())
            self.sentRecords = records
        }
    }
}

private func miSpeaksWatchSyncLog(_ message: String) {
    #if DEBUG
    print("[WatchStudioSync] \(message)")
    #endif
}
