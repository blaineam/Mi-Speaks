//
//  StudioVoiceInstallerIntegrityTests.swift
//  Mi SpeaksTests
//
//  The Studio Voices model arrives from a third-party mirror (or an asset
//  pack) and is verified by SHA-256 before MLX ever sees it. These tests pin
//  the hashing, the checksum rejection (a tampered file must be refused AND
//  deleted, so it can never look installed), and what refresh / removeAll do
//  with the files on disk. No network: files are written locally.
//

import CryptoKit
import XCTest
@testable import Mi_Speaks

@MainActor
final class StudioVoiceInstallerIntegrityTests: XCTestCase {

    private var scratch: URL!

    override func setUp() async throws {
        try await super.setUp()
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("studio-integrity-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: scratch)
        try await super.tearDown()
    }

    private func write(_ text: String, named name: String) throws -> URL {
        let url = scratch.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    // MARK: SHA-256

    func testSHA256MatchesKnownVectors() throws {
        // FIPS 180-2 test vectors.
        XCTAssertEqual(try StudioVoiceInstaller.sha256(of: write("abc", named: "abc")),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(try StudioVoiceInstaller.sha256(of: write("", named: "empty")),
                       "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    }

    func testSHA256StreamsAcrossChunkBoundaries() throws {
        // Larger than the 1 MiB read size, so several chunks are hashed.
        let url = scratch.appendingPathComponent("big")
        let bytes = Data((0..<(3 * (1 << 20) + 17)).map { UInt8($0 % 251) })
        try bytes.write(to: url)

        let streamed = try StudioVoiceInstaller.sha256(of: url)
        let direct = StudioVoiceInstallerIntegrityTests.oneShotSHA256(bytes)
        XCTAssertEqual(streamed, direct)
    }

    /// One-shot digest of the whole buffer — the streamed hash must agree.
    private static func oneShotSHA256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func testSHA256OfAMissingFileThrows() {
        XCTAssertThrowsError(try StudioVoiceInstaller.sha256(of: scratch.appendingPathComponent("nope")))
    }

    // MARK: verify(_:named:)

    func testATamperedModelIsRejectedAndDeleted() throws {
        let tampered = try write(#"{"not":"the real config"}"#, named: "config.json")

        XCTAssertThrowsError(try StudioVoiceInstaller.verify(tampered, named: "config.json")) { error in
            XCTAssertEqual(StudioVoiceInstaller.describe(error),
                           String(localized: "The downloaded voice model did not match its checksum. Please try again."))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: tampered.path),
                       "a file that failed its checksum must not be left behind looking installed")
    }

    func testTheWeightsAreVerifiedByTheirRemotePathsLastComponent() throws {
        // fetch() passes the remote path; verification keys on its file name.
        let weights = try write("definitely not 310 MB of weights", named: "w.safetensors")
        XCTAssertThrowsError(try StudioVoiceInstaller.verify(weights, named: "MLX_GPU/kokoro-v1_0.safetensors"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: weights.path))
    }

    func testFilesWithoutAPinnedHashPassUntouched() throws {
        let other = try write("unrelated bytes", named: "not-a-pinned-file.bin")
        XCTAssertNoThrow(try StudioVoiceInstaller.verify(other, named: "not-a-pinned-file.bin"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
    }

    func testATamperedVoicePackIsRejectedAndDeleted() throws {
        let pack = try write("voice pack bytes", named: "af_heart.npy")
        XCTAssertThrowsError(try StudioVoiceInstaller.verify(pack, named: "voices/af_heart.npy"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: pack.path))
    }

    func testEveryStudioVoiceHasAPinnedPack() {
        for voice in StudioVoice.all {
            XCTAssertNotNil(StudioVoiceInstaller.expectedHashes["\(voice.id).npy"], voice.id)
        }
    }

    func testExpectedHashesPinTheModelAndConfig() {
        XCTAssertTrue(StudioVoiceInstaller.expectedHashes.keys.contains("kokoro-v1_0.safetensors"))
        XCTAssertTrue(StudioVoiceInstaller.expectedHashes.keys.contains("config.json"))
        for digest in StudioVoiceInstaller.expectedHashes.values {
            XCTAssertEqual(digest.count, 64)
            XCTAssertTrue(digest.allSatisfy { $0.isHexDigit && !$0.isUppercase })
        }
    }

    // MARK: refresh / removeAll against the store on disk

    func testRefreshReflectsFilesOnDiskAndRemoveAllDeletesThem() throws {
        try XCTSkipIf(StudioVoiceStore.isModelInstalled,
                      "a real model is installed in this simulator; not deleting it")
        try XCTSkipIf(FileManager.default.fileExists(atPath: StudioVoiceStore.root.path),
                      "leaving an existing Studio Voices folder alone")
        defer { try? StudioVoiceStore.removeAll() }

        let installer = StudioVoiceInstaller()
        XCTAssertEqual(installer.phase, .notInstalled)

        // A full-size model (sparse, so nothing is actually written) plus one voice.
        try StudioVoiceStore.prepareDirectories()
        try Data("{}".utf8).write(to: StudioVoiceStore.configURL)
        FileManager.default.createFile(atPath: StudioVoiceStore.weightsURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: StudioVoiceStore.weightsURL)
        try handle.truncate(atOffset: 100_000_001)
        try handle.close()
        let voice = try XCTUnwrap(StudioVoice.all.first).id
        try Data(repeating: 1, count: 2_000).write(to: StudioVoiceStore.voiceURL(for: voice))

        installer.refresh()
        XCTAssertEqual(installer.phase, .installed)
        XCTAssertEqual(installer.installedVoices, [voice])
        XCTAssertFalse(installer.missingVoices.contains(voice))
        XCTAssertEqual(installer.missingVoices.count, StudioVoice.all.count - 1)

        installer.removeAll()
        XCTAssertEqual(installer.phase, .notInstalled)
        XCTAssertTrue(installer.installedVoices.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: StudioVoiceStore.root.path))
    }

    func testATruncatedModelDoesNotCountAsInstalled() throws {
        try XCTSkipIf(FileManager.default.fileExists(atPath: StudioVoiceStore.root.path),
                      "leaving an existing Studio Voices folder alone")
        defer { try? StudioVoiceStore.removeAll() }

        try StudioVoiceStore.prepareDirectories()
        try Data("{}".utf8).write(to: StudioVoiceStore.configURL)
        try Data(repeating: 0, count: 4_096).write(to: StudioVoiceStore.weightsURL)

        XCTAssertFalse(StudioVoiceStore.isModelInstalled, "a partial download must read as absent")
        XCTAssertEqual(StudioVoiceInstaller().phase, .notInstalled)
    }

    func testCancelWithNothingRunningLeavesTheInstallerIdle() {
        let installer = StudioVoiceInstaller()
        installer.cancel()
        XCTAssertFalse(installer.isBusy)
        XCTAssertNil(installer.downloadingVoice)
    }
}
