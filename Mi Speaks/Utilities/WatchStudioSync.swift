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
        var voices: [UUID: String] = [:]
        var bytes: [UUID: Int] = [:]

        init(held: [UUID: String], evicted: Set<String>, at: Date) {
            self.held = held
            self.evicted = evicted
            self.at = at
        }

        private static func byID<Value>(_ raw: Any?) -> [UUID: Value] {
            guard let raw = raw as? [String: Value] else { return [:] }
            return Dictionary(
                raw.compactMap { key, value in UUID(uuidString: key).map { ($0, value) } },
                uniquingKeysWith: { first, _ in first }
            )
        }

        init?(context: [String: Any]) {
            guard let held = context[Keys.held] as? [String: String],
                  let at = context[Keys.reportedAt] as? Double
            else { return nil }
            self.held = Self.byID(held)
            self.evicted = Set(context[Keys.evicted] as? [String] ?? [])
            self.at = Date(timeIntervalSince1970: at)
            self.voices = Self.byID(context[Keys.voices])
            self.bytes = Self.byID(context[Keys.bytes])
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
    private static let excludedKey = "MiSpeaks.WatchStudioSync.excluded"
    /// Where packs wait until their transfer finishes.
    private static var outbox: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("StudioPackOutbox", isDirectory: true)
    }

    // State below is owned by `queue`, except where noted.

    /// Documents to consider on activation and when the watch reports in.
    private var documents: (@Sendable () -> [(id: UUID, text: String)])?
    /// Packing progress, 0...1.
    private var packing: [UUID: Double] = [:]
    /// The last thing that went wrong, per document, until it is retried.
    private var failures: [UUID: String] = [:]
    /// Removals asked of the watch that it hasn't confirmed yet.
    private var removing: Set<UUID> = []
    private var progressTimer: DispatchSourceTimer?
    private var lastPackPublish = Date.distantPast

    /// Stop requests, read by a pack in progress. Guarded by `cancelLock`
    /// because they arrive while the queue is busy packing.
    private var cancelRequested: Set<UUID> = []
    private let cancelLock = NSLock()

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
        queue.async { self.consider(speechID: speechID, text: text, voice: voice, force: false) }
    }

    // MARK: - Controls

    /// Send a document now — also the way to retry, and to undo Stop or
    /// Remove. Uses its most complete preparation, preferring the voice the
    /// user reads in.
    func send(speechID: UUID) {
        setCancelRequested(speechID, false)
        queue.async {
            let text = SpeechText.of(speechID)
            self.excluded.remove(speechID.uuidString)
            self.failures[speechID] = nil
            let selected = self.defaults.string(forKey: SpeakEasy.selectedVoiceDefaultsKey)
            guard let summary = PreparedAudioStore.summaries(
                speechID: speechID, text: text, preferredVoice: selected
            ).first(where: \.isComplete) else {
                self.failures[speechID] = String(localized: "Prepare the whole document first.")
                self.publish()
                return
            }
            self.consider(speechID: speechID, text: text, voice: summary.voice, force: true)
        }
    }

    /// Stop packing or sending a document, and don't send it again on its own.
    func stop(speechID: UUID) {
        setCancelRequested(speechID, true)
        queue.async {
            self.excluded.insert(speechID.uuidString)
            self.cancelTransfers(for: speechID)
            self.packing[speechID] = nil
            self.setCancelRequested(speechID, false)
            self.publish()
        }
    }

    /// Delete a document's Studio audio from the watch, and don't send it
    /// again on its own.
    func removeFromWatch(speechID: UUID) {
        setCancelRequested(speechID, true)
        queue.async {
            self.excluded.insert(speechID.uuidString)
            self.cancelTransfers(for: speechID)
            self.packing[speechID] = nil
            self.failures[speechID] = nil
            self.setCancelRequested(speechID, false)
            if self.watchReport?.held[speechID] != nil {
                self.removing.insert(speechID)
                // Queued and delivered even if the watch is asleep now.
                self.session?.transferUserInfo([Keys.remove: speechID.uuidString])
            }
            self.publish()
        }
    }

    /// Remove every document's Studio audio from the watch.
    func removeAllFromWatch() {
        queue.async {
            let held = self.watchReport?.held.keys.map { $0 } ?? []
            for id in Set(held).union(self.packing.keys) {
                self.setCancelRequested(id, true)
                self.excluded.insert(id.uuidString)
                self.cancelTransfers(for: id)
                self.packing[id] = nil
                self.setCancelRequested(id, false)
            }
            for id in held { self.removing.insert(id) }
            if !held.isEmpty {
                self.session?.transferUserInfo([Keys.removeAll: true])
            }
            self.publish()
        }
    }

    private func setCancelRequested(_ id: UUID, _ requested: Bool) {
        cancelLock.lock(); defer { cancelLock.unlock() }
        if requested { cancelRequested.insert(id) } else { cancelRequested.remove(id) }
    }

    private func isCancelRequested(_ id: UUID) -> Bool {
        cancelLock.lock(); defer { cancelLock.unlock() }
        return cancelRequested.contains(id)
    }

    private func cancelTransfers(for speechID: UUID) {
        guard let session else { return }
        for transfer in session.outstandingFileTransfers
        where transfer.file.metadata?[Keys.speechID] as? String == speechID.uuidString {
            transfer.cancel()
            try? FileManager.default.removeItem(at: transfer.file.fileURL)
        }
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

    /// Documents the user stopped or removed; never sent automatically.
    private var excluded: Set<String> {
        get { Set(defaults.stringArray(forKey: Self.excludedKey) ?? []) }
        set { defaults.set(Array(newValue), forKey: Self.excludedKey) }
    }

    private var watchReport: WatchReport? {
        session.flatMap { WatchReport(context: $0.receivedApplicationContext) }
    }

    /// Sweep every document for complete preparations the watch lacks.
    private func sweep() {
        defer { publish() }
        guard canSend, let documents = documents?() else { return }
        let prepared = PreparedAudioStore.preparedVoices()
        let selected = defaults.string(forKey: SpeakEasy.selectedVoiceDefaultsKey)
        let excluded = self.excluded
        for document in documents where !excluded.contains(document.id.uuidString) {
            guard var voices = prepared[document.id], !voices.isEmpty else { continue }
            // The voice the user reads in now goes first.
            voices.sort { ($0 == selected ? 0 : 1) < ($1 == selected ? 0 : 1) }
            for voice in voices where isComplete(speechID: document.id, text: document.text, voice: voice) {
                consider(speechID: document.id, text: document.text, voice: voice, force: false)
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

    private func consider(speechID: UUID, text: String, voice: String, force: Bool) {
        guard canSend, StudioVoice.isStudioVoice(voice) else { return }
        guard force || !excluded.contains(speechID.uuidString) else { return }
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
        let report = watchReport
        if force {
            // Already there: nothing to do but say so.
            if report?.held[speechID] == fingerprint { publish(); return }
        } else {
            guard Self.needsSending(
                speechID: speechID, fingerprint: fingerprint,
                sent: sentRecords[speechID.uuidString], watch: report
            ) else { return }
        }
        if let session, session.outstandingFileTransfers.contains(where: {
            $0.file.metadata?[Keys.speechID] as? String == speechID.uuidString
                && $0.file.metadata?[Keys.fingerprint] as? String == fingerprint
        }) { return }

        packing[speechID] = 0
        failures[speechID] = nil
        publish()
        defer {
            packing[speechID] = nil
            publish()
        }
        do {
            guard let url = try buildPack(
                speechID: speechID, voice: voice, fingerprint: fingerprint,
                texts: texts, clips: clips
            ) else { return }
            send(url, speechID: speechID, fingerprint: fingerprint)
        } catch {
            failures[speechID] = error.localizedDescription
            miSpeaksWatchSyncLog("pack failed for \(speechID): \(error)")
        }
    }

    // MARK: - Status

    /// Work out every document's state and hand it to the UI.
    private func publish() {
        let available = canSend
        let reachable = session?.isReachable ?? false
        let report = watchReport
        var items: [UUID: WatchSyncStatus.Item] = [:]

        if let report {
            // A removal is done once the watch stops reporting the document.
            removing = removing.filter { report.held[$0] != nil }
            for (id, _) in report.held {
                items[id] = .init(
                    phase: removing.contains(id) ? .removing : .onWatch,
                    voiceName: report.voices[id], bytes: report.bytes[id]
                )
            }
        }
        let excluded = self.excluded
        for id in excluded.compactMap(UUID.init(uuidString:)) where items[id] == nil {
            items[id] = .init(phase: .stopped)
        }
        for (id, message) in failures {
            items[id, default: .init(phase: .failed(message))].phase = .failed(message)
        }
        var sending = false
        for transfer in session?.outstandingFileTransfers ?? [] {
            guard transfer.file.metadata?[Keys.kind] as? String == Keys.studioPack,
                  let raw = transfer.file.metadata?[Keys.speechID] as? String,
                  let id = UUID(uuidString: raw)
            else { continue }
            sending = true
            items[id, default: .init(phase: .onWatch)].phase = .sending(transfer.progress.fractionCompleted)
        }
        for (id, fraction) in packing {
            items[id, default: .init(phase: .packing(fraction))].phase = .packing(fraction)
        }
        updateProgressTimer(active: sending || !packing.isEmpty)

        let total = report?.bytes.values.reduce(0, +) ?? 0
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                let status = WatchSyncStatus.shared
                if status.isWatchAvailable != available { status.isWatchAvailable = available }
                if status.isReachable != reachable { status.isReachable = reachable }
                if status.items != items { status.items = items }
                if status.watchBytes != total { status.watchBytes = total }
            }
        }
    }

    /// Transfer progress has no callback, so it is read once a second while
    /// anything is moving.
    private func updateProgressTimer(active: Bool) {
        if active, progressTimer == nil {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 1, repeating: 1)
            timer.setEventHandler { [weak self] in self?.publish() }
            timer.resume()
            progressTimer = timer
        } else if !active, let timer = progressTimer {
            timer.cancel()
            progressTimer = nil
        }
    }

    // MARK: - Packing

    private func buildPack(
        speechID: UUID, voice: String, fingerprint: String,
        texts: [String], clips: [RenderedClip]
    ) throws -> URL? {
        let fm = FileManager.default
        try fm.createDirectory(at: Self.outbox, withIntermediateDirectories: true)
        let work = Self.outbox.appendingPathComponent("work-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        var sources: [StudioPack.Source] = []
        for (index, (text, clip)) in zip(texts, clips).enumerated() {
            if isCancelRequested(speechID) { return nil }
            if Date().timeIntervalSince(lastPackPublish) > 0.5 {
                lastPackPublish = Date()
                packing[speechID] = Double(index) / Double(clips.count)
                publish()
            }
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
        if isCancelRequested(speechID) {
            try? fm.removeItem(at: pack)
            return nil
        }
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
        cancelTransfers(for: speechID)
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

    func sessionReachabilityDidChange(_ session: WCSession) {
        queue.async { self.publish() }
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
        let failure = error?.localizedDescription
        queue.async {
            try? FileManager.default.removeItem(at: url)
            defer { self.publish() }
            if let failure {
                miSpeaksWatchSyncLog("transfer failed for \(id): \(failure)")
                // A stopped or superseded transfer is not a failure.
                let superseded = self.session?.outstandingFileTransfers.contains {
                    $0.file.metadata?[Keys.speechID] as? String == id
                } ?? false
                if let uuid = UUID(uuidString: id), !superseded, !self.excluded.contains(id) {
                    self.failures[uuid] = failure
                }
                return
            }
            var records = self.sentRecords
            records[id] = SentRecord(fingerprint: fingerprint, at: Date())
            self.sentRecords = records
        }
    }
}

/// What the UI shows about Studio audio on the watch.
@MainActor
final class WatchSyncStatus: ObservableObject {

    static let shared = WatchSyncStatus()

    enum Phase: Equatable {
        /// Re-encoding the prepared audio, 0...1.
        case packing(Double)
        /// Handed to WatchConnectivity, 0...1. Zero until the watch is in reach.
        case sending(Double)
        case onWatch
        case removing
        case failed(String)
        /// The user stopped or removed it; it won't be sent on its own.
        case stopped
    }

    struct Item: Equatable {
        var phase: Phase
        var voiceName: String?
        var bytes: Int?
    }

    /// A watch is paired and has Mi Speaks.
    @Published fileprivate(set) var isWatchAvailable = false
    @Published fileprivate(set) var isReachable = false
    @Published fileprivate(set) var items: [UUID: Item] = [:]
    /// Studio audio the watch reports holding.
    @Published fileprivate(set) var watchBytes = 0

    #if DEBUG
    func setForTesting(available: Bool, items: [UUID: Item]) {
        isWatchAvailable = available
        self.items = items
    }
    #endif
}

private func miSpeaksWatchSyncLog(_ message: String) {
    #if DEBUG
    print("[WatchStudioSync] \(message)")
    #endif
}
