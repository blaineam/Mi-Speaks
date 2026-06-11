//
//  WatchSpeechStoreTests.swift
//  Mi SpeaksTests
//
//  Watch library logic with mocked KVS, disabled CloudKit, and a temp-dir
//  cache — hermetic and deterministic.
//

import XCTest
@testable import Mi_Speaks

final class WatchSpeechStoreTests: XCTestCase {

    var kvs: MockKeyValueStore!
    var progressKVS: MockKeyValueStore!
    var progressStore: ProgressSyncStore!
    var defaults: UserDefaults!
    var cacheDir: URL!
    var store: WatchSpeechStore!

    let suiteName = "WatchSpeechStoreTests"

    override func setUp() {
        super.setUp()
        kvs = MockKeyValueStore()
        progressKVS = MockKeyValueStore()
        progressStore = ProgressSyncStore(store: progressKVS)
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
        cacheDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("watch-store-tests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        if let cacheDir {
            try? FileManager.default.removeItem(at: cacheDir)
        }
        kvs = nil
        progressKVS = nil
        progressStore = nil
        defaults = nil
        cacheDir = nil
        store = nil
        super.tearDown()
    }

    private func makeStore() -> WatchSpeechStore {
        return WatchSpeechStore(
            kvs: kvs,
            progressStore: progressStore,
            cloud: SpeechCloudStore(isEnabled: false),
            defaults: defaults,
            cacheDirectory: cacheDir,
            observeCloudChanges: false
        )
    }

    private func seedSpeeches(_ speeches: [Speech]) {
        kvs.storage[WatchSpeechStore.speechesKVSKey] = try? PropertyListEncoder().encode(speeches)
    }

    // MARK: - List decode + progress overlay

    func testRefreshDecodesSpeechListFromKVS() {
        let speeches = [Speech(id: UUID(), length: 100, playbackPosition: 10),
                        Speech(id: UUID(), length: 200, playbackPosition: 0)]
        seedSpeeches(speeches)
        store = makeStore()
        XCTAssertEqual(store.speeches.map { $0.id }, speeches.map { $0.id })
        XCTAssertEqual(store.speeches[0].playbackPosition, 10)
    }

    func testRefreshOverlaysNewerSyncedProgress() {
        let id = UUID()
        seedSpeeches([Speech(id: id, length: 100, playbackPosition: 10)])
        // Another device wrote much newer progress into the LWW store.
        let remote = [id.uuidString: PlaybackProgress(position: 77, updatedAt: Date().timeIntervalSince1970)]
        progressKVS.storage[ProgressSyncStore.kvsKey] = ProgressSyncStore.encode(remote)

        store = makeStore()
        XCTAssertEqual(store.speeches[0].playbackPosition, 77, "LWW progress must win over the KVS list snapshot")
    }

    func testRefreshHandlesMissingKVSData() {
        store = makeStore()
        XCTAssertTrue(store.speeches.isEmpty)
    }

    func testRefreshHandlesCorruptKVSData() {
        kvs.storage[WatchSpeechStore.speechesKVSKey] = Data([0x00, 0x01, 0x02])
        store = makeStore()
        XCTAssertTrue(store.speeches.isEmpty)
    }

    // MARK: - Watch-side progress recording (read-only library, writable progress)

    func testRecordProgressUpdatesLocalAndSyncStore() {
        let id = UUID()
        seedSpeeches([Speech(id: id, length: 100, playbackPosition: 0)])
        store = makeStore()

        store.recordProgress(id: id, position: 55)

        XCTAssertEqual(store.speeches[0].playbackPosition, 55)
        XCTAssertEqual(progressStore.progress(for: id)?.position, 55)
        XCTAssertNotNil(progressKVS.storage[ProgressSyncStore.kvsKey], "progress must be pushed to iCloud KVS for the phone")
    }

    // MARK: - Text cache

    func testCachedTextRoundTrip() throws {
        let id = UUID()
        store = makeStore()
        XCTAssertNil(store.cachedText(for: id))

        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try "Cached body.".write(to: cacheDir.appendingPathComponent("\(id.uuidString).txt"), atomically: true, encoding: .utf8)
        XCTAssertEqual(store.cachedText(for: id), "Cached body.")
    }

    func testTextPrefersCacheOverCloud() async throws {
        let id = UUID()
        store = makeStore()
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try "Offline body.".write(to: cacheDir.appendingPathComponent("\(id.uuidString).txt"), atomically: true, encoding: .utf8)

        let text = try await store.text(for: id)
        XCTAssertEqual(text, "Offline body.", "cached text must be served without a CloudKit fetch")
    }

    func testTextReturnsNilWhenUnavailable() async throws {
        store = makeStore()
        let text = try await store.text(for: UUID())
        XCTAssertNil(text, "disabled cloud + no cache must resolve to nil, not hang or throw")
    }

    // MARK: - Titles

    func testDeriveTitleFirstLineCapped() {
        XCTAssertEqual(WatchSpeechStore.deriveTitle(from: "Hello there.\nMore text"), "Hello there.")
        XCTAssertEqual(WatchSpeechStore.deriveTitle(from: "  \n "), "Empty Speech")
        XCTAssertEqual(WatchSpeechStore.deriveTitle(from: String(repeating: "x", count: 100)).count, 60)
    }

    func testTitleFallbackBeforeFetch() {
        let id = UUID()
        store = makeStore()
        XCTAssertEqual(store.title(for: id), "Speech")
    }
}
