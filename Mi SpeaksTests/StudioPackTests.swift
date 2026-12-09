//
//  StudioPackTests.swift
//  Mi SpeaksTests
//
//  Studio audio carried to the watch: the pack format, the watch's library of
//  unpacked documents, the phone's decision to send, and the watch playing a
//  synced clip instead of rendering the passage with a system voice.
//

import AVFoundation
import XCTest
@testable import Mi_Speaks

final class StudioPackTests: XCTestCase {

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("StudioPackTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func audio(_ name: String, bytes: Int, seed: UInt8) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data((0..<bytes).map { UInt8(truncatingIfNeeded: $0) &+ seed }).write(to: url)
        return url
    }

    private func pack(
        speechID: UUID, voice: String = "af_heart", texts: [String], name: String? = nil
    ) throws -> URL {
        let sources = try texts.enumerated().map { index, text in
            StudioPack.Source(
                text: text, duration: Double(index) + 1.5,
                words: [.init(location: 0, length: 3, start: 0.1 * Double(index))],
                audio: try audio("\(UUID().uuidString).m4a", bytes: 100 + index * 37, seed: UInt8(index))
            )
        }
        let url = folder.appendingPathComponent(name ?? "\(UUID().uuidString).mspk")
        try StudioPack.write(speechID: speechID, voice: voice, voiceName: "Heart", sources: sources, to: url)
        return url
    }

    // MARK: Format

    func testPackRoundTripsEveryClipByText() throws {
        let id = UUID()
        let url = try pack(speechID: id, texts: ["One sentence.", "Another one here.", "Third."])
        let header = try StudioPack.readHeader(from: url)
        XCTAssertEqual(header.speechID, id)
        XCTAssertEqual(header.voice, "af_heart")
        XCTAssertEqual(header.clips.map(\.text), ["One sentence.", "Another one here.", "Third."])

        let library = StudioPackLibrary(root: folder.appendingPathComponent("lib"))
        try library.install(packAt: url)

        let match = try XCTUnwrap(library.clip(speechID: id, text: "Another one here."))
        XCTAssertEqual(match.duration, 2.5)
        XCTAssertEqual(match.voiceName, "Heart")
        XCTAssertEqual(match.words, [.init(location: 0, length: 3, start: 0.1)])
        let bytes = try Data(contentsOf: match.url)
        XCTAssertEqual(bytes, Data((0..<137).map { UInt8(truncatingIfNeeded: $0) &+ 1 }),
                       "each clip must come back byte for byte, not shifted into its neighbour")
        XCTAssertNil(library.clip(speechID: id, text: "Not in the pack."))
        XCTAssertNil(library.clip(speechID: UUID(), text: "Third."))
    }

    func testSomethingThatIsNotAPackIsRefused() throws {
        let url = folder.appendingPathComponent("junk.mspk")
        try Data("hello, this is not a pack at all".utf8).write(to: url)
        XCTAssertThrowsError(try StudioPack.readHeader(from: url)) { error in
            XCTAssertEqual(error as? StudioPack.PackError, .notAPack)
        }
    }

    func testATruncatedPackIsRefusedAndInstallsNothing() throws {
        let id = UUID()
        let url = try pack(speechID: id, texts: ["One.", "Two."])
        let data = try Data(contentsOf: url)
        try data.prefix(data.count - 10).write(to: url)

        let library = StudioPackLibrary(root: folder.appendingPathComponent("lib"))
        XCTAssertThrowsError(try library.install(packAt: url))
        XCTAssertNil(library.clip(speechID: id, text: "One."))
        XCTAssertTrue(library.held().isEmpty)
    }

    /// A pack whose header (and nothing else) is attacker-chosen: real magic,
    /// real JSON header layout, hostile numbers.
    private func hostilePack(
        clips: [StudioPack.Clip], body: Int = 64, declaredHeaderLength: UInt32? = nil
    ) throws -> URL {
        let header = StudioPack.Header(
            speechID: UUID(), voice: "af_heart", voiceName: "Heart", fingerprint: "x", clips: clips
        )
        let json = try JSONEncoder().encode(header)
        var length = (declaredHeaderLength ?? UInt32(json.count)).littleEndian
        var data = StudioPack.magic
        data.append(Data(bytes: &length, count: 4))
        data.append(json)
        data.append(Data(repeating: 7, count: body))
        let url = folder.appendingPathComponent("\(UUID().uuidString).mspk")
        try data.write(to: url)
        return url
    }

    func testAHeaderLengthOverTheCapIsRefusedBeforeItIsRead() throws {
        let url = try hostilePack(clips: [], declaredHeaderLength: 0xFFFF_FFF0)
        XCTAssertThrowsError(try StudioPack.readHeader(from: url)) { error in
            XCTAssertEqual(error as? StudioPack.PackError, .truncated)
        }
        let library = StudioPackLibrary(root: folder.appendingPathComponent("lib"))
        XCTAssertThrowsError(try library.install(packAt: url))
        XCTAssertTrue(library.held().isEmpty)
    }

    func testClipsOutsideTheFileBodyAreRefusedWithoutTrapping() throws {
        let hostile: [(String, StudioPack.Clip)] = [
            ("negative offset", .init(text: "a", duration: 1, words: [], offset: -1, length: 4)),
            ("negative length", .init(text: "a", duration: 1, words: [], offset: 0, length: -4)),
            ("length past the end", .init(text: "a", duration: 1, words: [], offset: 0, length: 65)),
            ("offset past the end", .init(text: "a", duration: 1, words: [], offset: 65, length: 0)),
            ("huge length", .init(text: "a", duration: 1, words: [], offset: 0, length: Int.max)),
            ("overflowing sum", .init(text: "a", duration: 1, words: [], offset: Int.max, length: Int.max)),
        ]
        for (name, clip) in hostile {
            let library = StudioPackLibrary(root: folder.appendingPathComponent("lib-\(UUID().uuidString)"))
            let url = try hostilePack(clips: [clip])
            XCTAssertThrowsError(try library.install(packAt: url), name) { error in
                XCTAssertEqual(error as? StudioPack.PackError, .truncated, name)
            }
            XCTAssertTrue(library.held().isEmpty, name)
        }
    }

    func testAClipExactlyFillingTheBodyIsStillAccepted() throws {
        let library = StudioPackLibrary(root: folder.appendingPathComponent("lib"))
        let url = try hostilePack(clips: [.init(text: "a", duration: 1, words: [], offset: 0, length: 64)])
        XCTAssertNoThrow(try library.install(packAt: url))
    }

    func testFingerprintIgnoresOrderButNotContent() {
        let a = StudioPack.fingerprint(voice: "af_heart", clips: [("One.", 1), ("Two.", 2)])
        let b = StudioPack.fingerprint(voice: "af_heart", clips: [("Two.", 2), ("One.", 1)])
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, StudioPack.fingerprint(voice: "bm_george", clips: [("One.", 1), ("Two.", 2)]))
        XCTAssertNotEqual(a, StudioPack.fingerprint(voice: "af_heart", clips: [("One.", 1), ("Two!", 2)]))
        XCTAssertNotEqual(a, StudioPack.fingerprint(voice: "af_heart", clips: [("One.", 1), ("Two.", 2.5)]))
    }

    // MARK: Library

    func testANewPackReplacesTheOldOneForThatSpeech() throws {
        let id = UUID()
        let library = StudioPackLibrary(root: folder.appendingPathComponent("lib"))
        try library.install(packAt: pack(speechID: id, texts: ["Old text."]))
        try library.install(packAt: pack(speechID: id, voice: "bm_george", texts: ["New text."]))

        XCTAssertNil(library.clip(speechID: id, text: "Old text."), "an edited document must not keep serving old audio")
        XCTAssertNotNil(library.clip(speechID: id, text: "New text."))
        XCTAssertEqual(library.held().count, 1)
    }

    func testTheLibrarySurvivesARelaunch() throws {
        let id = UUID()
        let root = folder.appendingPathComponent("lib")
        let header = try StudioPack.readHeader(from: pack(speechID: id, texts: ["Kept."], name: "a.mspk"))
        try StudioPackLibrary(root: root).install(packAt: folder.appendingPathComponent("a.mspk"))

        let relaunched = StudioPackLibrary(root: root)
        XCTAssertNotNil(relaunched.clip(speechID: id, text: "Kept."))
        XCTAssertEqual(relaunched.voiceName(for: id), "Heart")
        XCTAssertEqual(relaunched.held(), [id: header.fingerprint])
    }

    func testDeletedSpeechesArePruned() throws {
        let kept = UUID(), deleted = UUID()
        let library = StudioPackLibrary(root: folder.appendingPathComponent("lib"))
        try library.install(packAt: pack(speechID: kept, texts: ["A."]))
        try library.install(packAt: pack(speechID: deleted, texts: ["B."]))

        let evicted = library.prune(keeping: [kept])
        XCTAssertTrue(evicted.isEmpty, "a deleted speech is not an eviction for space")
        XCTAssertEqual(Set(library.held().keys), [kept])
        XCTAssertNil(StudioPackLibrary(root: library.root).clip(speechID: deleted, text: "B."))
    }

    func testOverBudgetDropsTheLeastRecentlyPlayed() throws {
        let old = UUID(), recent = UUID(), newest = UUID()
        // Each pack holds one clip of 100 bytes; room for two.
        let library = StudioPackLibrary(root: folder.appendingPathComponent("lib"), budget: 250)
        try library.install(packAt: pack(speechID: old, texts: ["A."]))
        try library.install(packAt: pack(speechID: recent, texts: ["B."]))
        try library.install(packAt: pack(speechID: newest, texts: ["C."]))
        library.markUsed(old, at: Date(timeIntervalSinceNow: -300))
        library.markUsed(recent, at: Date(timeIntervalSinceNow: -60))
        library.markUsed(newest, at: Date())
        let oldFingerprint = library.held()[old]

        // Played order must survive a relaunch.
        let relaunched = StudioPackLibrary(root: library.root, budget: 250)
        XCTAssertEqual(relaunched.prune(keeping: nil), [oldFingerprint].compactMap { $0 })
        XCTAssertEqual(Set(relaunched.held().keys), [recent, newest])
    }

    func testTheMostRecentDocumentIsKeptEvenIfItAloneIsOverBudget() throws {
        let id = UUID()
        let library = StudioPackLibrary(root: folder.appendingPathComponent("lib"), budget: 10)
        try library.install(packAt: pack(speechID: id, texts: ["A long book."]))
        XCTAssertTrue(library.prune(keeping: nil).isEmpty)
        XCTAssertNotNil(library.clip(speechID: id, text: "A long book."))
    }

    // MARK: Phone: when to send

    private let id = UUID()

    func testSendsWhatTheWatchHasNeverHad() {
        XCTAssertTrue(WatchStudioSync.needsSending(speechID: id, fingerprint: "f1", sent: nil, watch: nil))
        let report = WatchStudioSync.WatchReport(held: [:], evicted: [], at: Date())
        XCTAssertTrue(WatchStudioSync.needsSending(speechID: id, fingerprint: "f1", sent: nil, watch: report))
    }

    func testDoesNotSendWhatTheWatchHolds() {
        let report = WatchStudioSync.WatchReport(held: [id: "f1"], evicted: [], at: Date())
        XCTAssertFalse(WatchStudioSync.needsSending(speechID: id, fingerprint: "f1", sent: nil, watch: report))
    }

    func testSendsAgainWhenThePreparationChanged() {
        let report = WatchStudioSync.WatchReport(held: [id: "f1"], evicted: [], at: Date())
        let sent = WatchStudioSync.SentRecord(fingerprint: "f1", at: Date())
        XCTAssertTrue(WatchStudioSync.needsSending(speechID: id, fingerprint: "f2", sent: sent, watch: report))
    }

    func testDoesNotResendWhatTheWatchDroppedForSpace() {
        let report = WatchStudioSync.WatchReport(held: [:], evicted: ["f1"], at: Date())
        XCTAssertFalse(WatchStudioSync.needsSending(speechID: id, fingerprint: "f1", sent: nil, watch: report))
    }

    func testDoesNotRepeatATransferTheWatchHasNotReportedOnYet() {
        let sent = WatchStudioSync.SentRecord(fingerprint: "f1", at: Date())
        XCTAssertFalse(WatchStudioSync.needsSending(speechID: id, fingerprint: "f1", sent: sent, watch: nil))
        let before = WatchStudioSync.WatchReport(held: [:], evicted: [], at: Date(timeIntervalSinceNow: -3600))
        XCTAssertFalse(WatchStudioSync.needsSending(speechID: id, fingerprint: "f1", sent: sent, watch: before))
    }

    func testResendsWhenTheWatchReportsLaterThatItLostIt() {
        let sent = WatchStudioSync.SentRecord(fingerprint: "f1", at: Date(timeIntervalSinceNow: -3600))
        let after = WatchStudioSync.WatchReport(held: [:], evicted: [], at: Date())
        XCTAssertTrue(WatchStudioSync.needsSending(speechID: id, fingerprint: "f1", sent: sent, watch: after))
    }

    func testReadsTheWatchReportFromTheApplicationContext() throws {
        let report = try XCTUnwrap(WatchStudioSync.WatchReport(context: [
            StudioPack.Transfer.held: [id.uuidString: "f1", "not-a-uuid": "f2"],
            StudioPack.Transfer.evicted: ["f3"],
            StudioPack.Transfer.reportedAt: 1_000.0,
        ]))
        XCTAssertEqual(report.held, [id: "f1"])
        XCTAssertEqual(report.evicted, ["f3"])
        XCTAssertEqual(report.at, Date(timeIntervalSince1970: 1_000))
        XCTAssertNil(WatchStudioSync.WatchReport(context: [:]), "a context from before this feature is not a report")
    }

    func testTheWatchReportCarriesVoicesAndSizes() throws {
        let report = try XCTUnwrap(WatchStudioSync.WatchReport(context: [
            StudioPack.Transfer.held: [id.uuidString: "f1"],
            StudioPack.Transfer.voices: [id.uuidString: "Heart"],
            StudioPack.Transfer.bytes: [id.uuidString: 4_096],
            StudioPack.Transfer.reportedAt: 1_000.0,
        ]))
        XCTAssertEqual(report.voices, [id: "Heart"])
        XCTAssertEqual(report.bytes, [id: 4_096])
    }

    func testRemovingFromTheWatchLibraryReportsWhatWasHeld() throws {
        let id = UUID()
        let library = StudioPackLibrary(root: folder.appendingPathComponent("lib"))
        try library.install(packAt: pack(speechID: id, texts: ["A."]))
        let detail = try XCTUnwrap(library.details()[id])
        XCTAssertEqual(detail.voiceName, "Heart")
        XCTAssertEqual(detail.bytes, 100)

        XCTAssertEqual(library.remove(id), detail.fingerprint, "the watch reports it so the phone won't resend it")
        XCTAssertNil(library.remove(id))
        XCTAssertNil(library.clip(speechID: id, text: "A."))
    }

    func testFindsPreparedStudioVoicesOnDisk() throws {
        let root = folder.appendingPathComponent("prepared")
        let a = UUID(), b = UUID()
        for name in [
            "\(a.uuidString)-af_heart",
            "\(a.uuidString)-af_heart+am_michael",
            "\(a.uuidString)-af_heart-3k2j1-s3",   // legacy layout
            "\(b.uuidString)-Samantha",            // not a Studio voice
            "unrelated",
        ] {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent(name), withIntermediateDirectories: true
            )
        }
        let found = PreparedAudioStore.preparedVoices(in: root)
        XCTAssertEqual(Set(found[a] ?? []), ["af_heart", "af_heart,am_michael"])
        XCTAssertNil(found[b])
    }

    // MARK: Encoding

    private func sineWAV(seconds: Double, sampleRate: Double = 24_000) throws -> URL {
        let url = folder.appendingPathComponent("\(UUID().uuidString).wav")
        let format = try XCTUnwrap(AVAudioFormat(
            commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1, interleaved: true
        ))
        let frames = AVAudioFrameCount(seconds * sampleRate)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let samples = try XCTUnwrap(buffer.int16ChannelData)[0]
        for i in 0..<Int(frames) {
            samples[i] = Int16(8_000 * sin(2 * .pi * 220 * Double(i) / sampleRate))
        }
        do {
            let file = try AVAudioFile(
                forWriting: url, settings: format.settings,
                commonFormat: .pcmFormatInt16, interleaved: true
            )
            try file.write(from: buffer)
        }
        return url
    }

    func testClipsAreReencodedSmallerAtTheSameLength() throws {
        let wav = try sineWAV(seconds: 3)
        let caf = folder.appendingPathComponent("out.caf")
        try WatchStudioSync.encodeAAC(from: wav, to: caf)

        let wavSize = try XCTUnwrap(wav.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        let cafSize = try XCTUnwrap(caf.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        // 32 kbps is 4 KB a second; the WAV is 48 KB a second. Allow for
        // headers and the encoder overshooting on a pure tone.
        XCTAssertLessThan(cafSize * 6, wavSize, "AAC should be a small fraction of the WAV (\(cafSize) of \(wavSize))")
        XCTAssertNil(try Data(contentsOf: caf).range(of: Data("free".utf8)), "padding is stripped")

        let player = try AVAudioPlayer(contentsOf: caf)
        XCTAssertEqual(player.duration, 3, accuracy: 0.01, "word timings assume the clip keeps its length")
    }
}

// MARK: - Watch playback

@MainActor
final class StudioPackPlaybackTests: XCTestCase {

    func testRateFollowsTheUtteranceSpeed() {
        let normal = AVSpeechUtterance(string: "Hi.")
        XCTAssertEqual(RenderedSpeechSynthesizer.playerRate(for: normal), 1, accuracy: 0.001)
        let fast = AVSpeechUtterance(string: "Hi.")
        fast.rate = AVSpeechUtteranceDefaultSpeechRate * 1.5
        XCTAssertEqual(RenderedSpeechSynthesizer.playerRate(for: fast), 1.5, accuracy: 0.001)
        let extreme = AVSpeechUtterance(string: "Hi.")
        extreme.rate = AVSpeechUtteranceMaximumSpeechRate
        XCTAssertLessThanOrEqual(RenderedSpeechSynthesizer.playerRate(for: extreme), 2)
    }

    private func library(holding text: String, for speechID: UUID) throws -> StudioPackLibrary {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("StudioPackPlayback-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }

        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 12_000))
        buffer.frameLength = 12_000
        let wav = folder.appendingPathComponent("clip.wav")
        do {
            let file = try AVAudioFile(forWriting: wav, settings: format.settings)
            try file.write(from: buffer)
        }
        let m4a = folder.appendingPathComponent("clip.caf")
        try WatchStudioSync.encodeAAC(from: wav, to: m4a)
        let pack = folder.appendingPathComponent("p.mspk")
        try StudioPack.write(
            speechID: speechID, voice: "af_heart", voiceName: "Heart",
            sources: [.init(text: text, duration: 0.5,
                            words: [.init(location: 0, length: 5, start: 0)], audio: m4a)],
            to: pack
        )
        let library = StudioPackLibrary(root: folder.appendingPathComponent("lib"))
        try library.install(packAt: pack)
        return library
    }

    func testTheModelNamesTheSyncedVoice() throws {
        let id = UUID()
        let player = WatchPlayerModel(synthesizer: MockSpeakingSynthesizer())
        player.load(speechID: id, text: "Hello there.", position: 0)
        XCTAssertNil(player.studioVoiceName)

        player.studioLibrary = try library(holding: "Hello there.", for: id)
        XCTAssertEqual(player.studioVoiceName, "Heart")

        player.load(speechID: UUID(), text: "Something else.", position: 0)
        XCTAssertNil(player.studioVoiceName, "another document has no synced audio")
    }

    /// The passage plays from the synced clip — no system-voice render — and
    /// its words are highlighted from the phone's timings.
    func testASyncedPassagePlaysTheStudioClip() throws {
        let id = UUID()
        let synthesizer = RenderedSpeechSynthesizer()
        synthesizer.studioLibrary = try library(holding: "Hello there.", for: id)
        synthesizer.studioSpeechID = id

        let delegate = RecordingDelegate()
        synthesizer.delegate = delegate
        let played = expectation(description: "diagnostic")
        var seen: PlaybackDiagnostic?
        synthesizer.onDiagnostic = { diag in
            seen = diag
            played.fulfill()
        }
        let word = expectation(description: "word")
        delegate.onWord = { range in
            XCTAssertEqual(range, NSRange(location: 0, length: 5))
            word.fulfill()
        }
        synthesizer.speak(AVSpeechUtterance(string: "Hello there."))
        wait(for: [played, word], timeout: 5)
        XCTAssertEqual(seen?.studio, true)
        XCTAssertEqual(seen?.fileDuration, 0.5)
        synthesizer.stopSpeaking(at: .immediate)

        // The clip belongs to the library and must survive stopping.
        XCTAssertNotNil(synthesizer.studioLibrary?.clip(speechID: id, text: "Hello there."))
    }
}

private final class RecordingDelegate: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    var onWord: ((NSRange) -> Void)?

    func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        willSpeakRangeOfSpeechString characterRange: NSRange,
        utterance: AVSpeechUtterance
    ) {
        let callback = onWord
        onWord = nil
        callback?(characterRange)
    }
}
