//
//  WatchStudioSyncTests.swift
//  Mi SpeaksTests
//
//  The phone side of Studio-audio sync to Apple Watch, complementing
//  StudioPackTests (pack format, resend rules): the user's Stop / Send /
//  Remove controls as the status the UI shows, and the AAC encode + CAF
//  "free"-chunk strip that every pack goes through. The unit-test host never
//  activates WatchConnectivity, so nothing is transferred.
//

import AVFoundation
import XCTest
@testable import Mi_Speaks

@MainActor
final class WatchStudioSyncTests: XCTestCase {

    private static let excludedKey = "MiSpeaks.WatchStudioSync.excluded"
    private var scratch: URL!
    private var touched: [UUID] = []

    override func setUp() async throws {
        try await super.setUp()
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("watch-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        let ids = Set(touched.map(\.uuidString))
        let excluded = UserDefaults.standard.stringArray(forKey: Self.excludedKey) ?? []
        UserDefaults.standard.set(excluded.filter { !ids.contains($0) }, forKey: Self.excludedKey)
        try? FileManager.default.removeItem(at: scratch)
        try await super.tearDown()
    }

    /// Bounded wait for the status the sync queue publishes to the main actor.
    private func waitForPhase(
        of id: UUID, timeout: Duration = .seconds(5),
        _ matches: (WatchSyncStatus.Phase?) -> Bool
    ) async -> WatchSyncStatus.Phase? {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline {
            let phase = WatchSyncStatus.shared.items[id]?.phase
            if matches(phase) { return phase }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return WatchSyncStatus.shared.items[id]?.phase
    }

    private var excluded: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: Self.excludedKey) ?? [])
    }

    // MARK: Controls → status

    func testStopShowsStoppedAndIsRemembered() async {
        let id = UUID()
        touched.append(id)

        WatchStudioSync.shared.stop(speechID: id)

        let phase = await waitForPhase(of: id) { $0 == .stopped }
        XCTAssertEqual(phase, .stopped)
        XCTAssertTrue(excluded.contains(id.uuidString), "a stopped document is never sent again on its own")
    }

    func testSendingAnUnpreparedDocumentFailsAndUndoesStop() async {
        let id = UUID()
        touched.append(id)
        WatchStudioSync.shared.stop(speechID: id)
        _ = await waitForPhase(of: id) { $0 == .stopped }

        WatchStudioSync.shared.send(speechID: id)

        let phase = await waitForPhase(of: id) {
            if case .failed = $0 { return true }
            return false
        }
        XCTAssertEqual(phase, .failed(String(localized: "Prepare the whole document first.")))
        XCTAssertFalse(excluded.contains(id.uuidString), "Send is also how Stop is undone")

        // Remove clears the failure and stops it again.
        WatchStudioSync.shared.removeFromWatch(speechID: id)
        let after = await waitForPhase(of: id) { $0 == .stopped }
        XCTAssertEqual(after, .stopped)
        XCTAssertTrue(excluded.contains(id.uuidString))
    }

    // MARK: Pack audio

    /// One second of a 440 Hz tone as PCM CAF.
    private func writeTone(to url: URL, seconds: Double = 1, sampleRate: Double = 24_000) throws -> AVAudioFramePosition {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1))
        let frames = AVAudioFrameCount(seconds * sampleRate)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        for i in 0..<Int(frames) {
            samples[i] = 0.3 * sinf(2 * .pi * 440 * Float(i) / Float(sampleRate))
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        return AVAudioFramePosition(frames)
    }

    func testEncodeAACProducesASmallerAACFileOfTheSameLength() throws {
        let source = scratch.appendingPathComponent("tone.caf")
        let packed = scratch.appendingPathComponent("tone-aac.caf")
        let frames = try writeTone(to: source)

        try WatchStudioSync.encodeAAC(from: source, to: packed)

        let output = try AVAudioFile(forReading: packed)
        XCTAssertEqual(output.fileFormat.streamDescription.pointee.mFormatID, kAudioFormatMPEG4AAC)
        XCTAssertEqual(output.fileFormat.sampleRate, 24_000)
        XCTAssertEqual(Double(output.length), Double(frames), accuracy: 2_048,
                       "the clip keeps its duration, so word timings stay aligned")
        let inBytes = try XCTUnwrap(try source.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        let outBytes = try XCTUnwrap(try packed.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        XCTAssertLessThan(outBytes, inBytes / 4, "AAC at 32 kbps is far smaller than PCM")
        XCTAssertNil(try Data(contentsOf: packed).range(of: Data("free".utf8)),
                     "the reserved free chunk is stripped from every pack clip")
    }

    func testEncodeAACOfAMissingSourceThrows() {
        XCTAssertThrowsError(try WatchStudioSync.encodeAAC(
            from: scratch.appendingPathComponent("missing.caf"),
            to: scratch.appendingPathComponent("out.caf")
        ))
    }

    private func chunk(_ type: String, _ payload: Data, size: Int64? = nil) -> Data {
        var data = Data(type.utf8)
        var big = (size ?? Int64(payload.count)).bigEndian
        data.append(Data(bytes: &big, count: 8))
        data.append(payload)
        return data
    }

    func testRemoveFreeChunksDropsOnlyFreeChunks() throws {
        let header = Data("caff".utf8) + Data([0, 1, 0, 0])
        let desc = chunk("desc", Data(repeating: 7, count: 32))
        let free = chunk("free", Data(repeating: 0, count: 4_000))
        let audio = chunk("data", Data(repeating: 9, count: 100), size: -1)
        let url = scratch.appendingPathComponent("chunks.caf")
        try (header + desc + free + audio).write(to: url)

        try WatchStudioSync.removeFreeChunks(from: url)

        XCTAssertEqual(try Data(contentsOf: url), header + desc + audio)
    }

    func testRemoveFreeChunksLeavesOtherFilesUntouched() throws {
        let header = Data("caff".utf8) + Data([0, 1, 0, 0])
        let clean = header + chunk("desc", Data(repeating: 1, count: 32)) + chunk("data", Data(repeating: 2, count: 10))
        let cleanURL = scratch.appendingPathComponent("clean.caf")
        try clean.write(to: cleanURL)
        try WatchStudioSync.removeFreeChunks(from: cleanURL)
        XCTAssertEqual(try Data(contentsOf: cleanURL), clean)

        let notCAF = Data("RIFF....WAVEfree".utf8)
        let wavURL = scratch.appendingPathComponent("x.wav")
        try notCAF.write(to: wavURL)
        try WatchStudioSync.removeFreeChunks(from: wavURL)
        XCTAssertEqual(try Data(contentsOf: wavURL), notCAF)
    }
}
