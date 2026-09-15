//
//  WatchSpeechStoreTests.swift
//  Mi SpeaksTests
//
//  Watch library logic with mocked KVS, disabled CloudKit, and a temp-dir
//  cache — hermetic and deterministic.
//

import XCTest
@testable import Mi_Speaks

@MainActor
final class WatchSpeechStoreTests: XCTestCase {

    var kvs: MockKeyValueStore!
    var progressKVS: MockKeyValueStore!
    var progressStore: ProgressSyncStore!
    var defaults: UserDefaults!
    var cacheDir: URL!
    var store: WatchSpeechStore!

    let suiteName = "WatchSpeechStoreTests"

    override func setUp() async throws {
        try await super.setUp()
        kvs = MockKeyValueStore()
        progressKVS = MockKeyValueStore()
        progressStore = ProgressSyncStore(store: progressKVS)
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
        cacheDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("watch-store-tests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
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
        try await super.tearDown()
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

// MARK: - CloudKit mirror upsert planning (pure, hermetic)

/// The phone-side bulk mirror that lets the watch cold-load any speech:
/// hash diffing (one-shot migration + incremental no-op) and batching.
@MainActor
final class SpeechCloudMirrorTests: XCTestCase {

    private func makeTexts(_ count: Int) -> [(id: UUID, text: String)] {
        return (0..<count).map { (UUID(), "Speech body number \($0).") }
    }

    // MARK: contentHash

    func testContentHashIsStableAndDistinct() {
        XCTAssertEqual(
            SpeechCloudStore.contentHash("Hello"),
            SpeechCloudStore.contentHash("Hello"),
            "hash must be stable across calls (and launches — no seeded hashValue)"
        )
        XCTAssertNotEqual(SpeechCloudStore.contentHash("Hello"), SpeechCloudStore.contentHash("Hello!"))
        XCTAssertEqual(SpeechCloudStore.contentHash("Hello").count, 64, "SHA-256 hex")
    }

    // MARK: pendingUpserts

    func testEmptyMirrorStatePerformsOneShotMigration() {
        let texts = makeTexts(5)
        let pending = SpeechCloudStore.pendingUpserts(texts: texts, mirrored: [:])
        XCTAssertEqual(pending.map { $0.id }, texts.map { $0.id }, "no mirror state → every body uploads")
    }

    func testAlreadyMirroredBodiesAreSkipped() {
        let texts = makeTexts(3)
        let mirrored = [texts[1].id.uuidString: SpeechCloudStore.contentHash(texts[1].text)]
        let pending = SpeechCloudStore.pendingUpserts(texts: texts, mirrored: mirrored)
        XCTAssertEqual(pending.map { $0.id }, [texts[0].id, texts[2].id])
    }

    func testEditedBodyBecomesPendingAgain() {
        let id = UUID()
        let mirrored = [id.uuidString: SpeechCloudStore.contentHash("old body")]
        let pending = SpeechCloudStore.pendingUpserts(texts: [(id, "new body")], mirrored: mirrored)
        XCTAssertEqual(pending.count, 1)
    }

    func testFullyMirroredLibraryIsIncrementalNoOp() {
        let texts = makeTexts(4)
        let mirrored = Dictionary(uniqueKeysWithValues: texts.map {
            ($0.id.uuidString, SpeechCloudStore.contentHash($0.text))
        })
        XCTAssertTrue(SpeechCloudStore.pendingUpserts(texts: texts, mirrored: mirrored).isEmpty)
    }

    // MARK: batches

    func testBatchesChunkAtBatchSizePreservingOrder() {
        let texts = makeTexts(45)
        let batches = SpeechCloudStore.batches(texts, size: 20)
        XCTAssertEqual(batches.map { $0.count }, [20, 20, 5])
        XCTAssertEqual(batches.flatMap { $0.map { $0.id } }, texts.map { $0.id })
    }

    func testBatchesExactMultipleAndEmpty() {
        XCTAssertEqual(SpeechCloudStore.batches(makeTexts(40), size: 20).map { $0.count }, [20, 20])
        XCTAssertTrue(SpeechCloudStore.batches([], size: 20).isEmpty)
        XCTAssertTrue(SpeechCloudStore.batches(makeTexts(3), size: 0).isEmpty, "degenerate size must not crash")
    }

    func testDefaultBatchSizeStaysWellUnderCloudKitLimit() {
        XCTAssertLessThanOrEqual(SpeechCloudStore.mirrorBatchSize, 400)
        XCTAssertGreaterThan(SpeechCloudStore.mirrorBatchSize, 0)
    }

    // MARK: disabled store stays inert

    func testMirrorAllOnDisabledStoreIsInert() {
        // No injected database + disabled → must return before ever touching
        // the lazy CKDatabase (which would spin up CloudKit in tests).
        let store = SpeechCloudStore(isEnabled: false)
        store.mirrorAll(texts: makeTexts(3))
        store.upsert(id: UUID(), text: "body")
        store.delete(id: UUID())
    }
}
