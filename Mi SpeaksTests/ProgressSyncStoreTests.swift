//
//  ProgressSyncStoreTests.swift
//  Mi SpeaksTests
//
//  Hermetic: uses an in-memory mock key-value store — never touches iCloud.
//

import XCTest
@testable import Mi_Speaks

final class MockKeyValueStore: KeyValueSyncing {
    var storage: [String: Data] = [:]
    var synchronizeCount = 0

    func data(forKey aKey: String) -> Data? {
        return storage[aKey]
    }

    func set(_ aData: Data?, forKey aKey: String) {
        storage[aKey] = aData
    }

    @discardableResult
    func synchronize() -> Bool {
        synchronizeCount += 1
        return true
    }
}

@MainActor
final class ProgressSyncStoreTests: XCTestCase {

    var kvs: MockKeyValueStore!
    var store: ProgressSyncStore!

    override func setUp() async throws {
        try await super.setUp()
        kvs = MockKeyValueStore()
        store = ProgressSyncStore(store: kvs)
    }

    override func tearDown() async throws {
        kvs = nil
        store = nil
        try await super.tearDown()
    }

    // MARK: - Last-writer-wins merge (pure)

    func testMergeNewerRemoteWins() {
        let id = UUID().uuidString
        let local = [id: PlaybackProgress(position: 100, updatedAt: 1_000)]
        let remote = [id: PlaybackProgress(position: 250, updatedAt: 2_000)]
        let merged = ProgressSyncStore.merge(local: local, remote: remote)
        XCTAssertEqual(merged[id]?.position, 250)
    }

    func testMergeNewerLocalWins() {
        let id = UUID().uuidString
        let local = [id: PlaybackProgress(position: 100, updatedAt: 3_000)]
        let remote = [id: PlaybackProgress(position: 250, updatedAt: 2_000)]
        let merged = ProgressSyncStore.merge(local: local, remote: remote)
        XCTAssertEqual(merged[id]?.position, 100)
    }

    func testMergeTiePrefersLocal() {
        let id = UUID().uuidString
        let local = [id: PlaybackProgress(position: 100, updatedAt: 2_000)]
        let remote = [id: PlaybackProgress(position: 250, updatedAt: 2_000)]
        let merged = ProgressSyncStore.merge(local: local, remote: remote)
        XCTAssertEqual(merged[id]?.position, 100)
    }

    func testMergeUnionsDisjointKeys() {
        let a = UUID().uuidString
        let b = UUID().uuidString
        let local = [a: PlaybackProgress(position: 1, updatedAt: 1)]
        let remote = [b: PlaybackProgress(position: 2, updatedAt: 2)]
        let merged = ProgressSyncStore.merge(local: local, remote: remote)
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged[a]?.position, 1)
        XCTAssertEqual(merged[b]?.position, 2)
    }

    // MARK: - Record / read

    func testRecordPersistsAndReadsBack() {
        let id = UUID()
        store.record(id: id, position: 42, at: Date(timeIntervalSince1970: 10_000))
        XCTAssertEqual(store.progress(for: id)?.position, 42)
        XCTAssertEqual(store.progress(for: id)?.updatedAt, 10_000)
        XCTAssertNotNil(kvs.storage[ProgressSyncStore.kvsKey], "record must push to KVS")
        XCTAssertGreaterThan(kvs.synchronizeCount, 0)
    }

    func testRecordIgnoresOlderWrite() {
        let id = UUID()
        store.record(id: id, position: 42, at: Date(timeIntervalSince1970: 10_000))
        store.record(id: id, position: 5, at: Date(timeIntervalSince1970: 9_000))
        XCTAssertEqual(store.progress(for: id)?.position, 42, "Older timestamp must not clobber newer progress")
    }

    func testRemoveDeletesEntry() {
        let id = UUID()
        store.record(id: id, position: 42)
        store.remove(id: id)
        XCTAssertNil(store.progress(for: id))
    }

    // MARK: - External merge

    func testMergeExternalChangesAppliesNewerRemote() {
        let id = UUID()
        store.record(id: id, position: 10, at: Date(timeIntervalSince1970: 1_000))

        // Simulate the other device writing newer progress into KVS.
        let remote = [id.uuidString: PlaybackProgress(position: 99, updatedAt: 2_000)]
        kvs.storage[ProgressSyncStore.kvsKey] = ProgressSyncStore.encode(remote)

        store.mergeExternalChanges()
        XCTAssertEqual(store.progress(for: id)?.position, 99)

        // And the merged result must be written back for convergence.
        let written = ProgressSyncStore.decode(kvs.storage[ProgressSyncStore.kvsKey])
        XCTAssertEqual(written?[id.uuidString]?.position, 99)
    }

    func testMergeExternalChangesKeepsNewerLocal() {
        let id = UUID()
        store.record(id: id, position: 10, at: Date(timeIntervalSince1970: 5_000))

        let remote = [id.uuidString: PlaybackProgress(position: 99, updatedAt: 2_000)]
        kvs.storage[ProgressSyncStore.kvsKey] = ProgressSyncStore.encode(remote)

        store.mergeExternalChanges()
        XCTAssertEqual(store.progress(for: id)?.position, 10)
    }

    func testInitLoadsExistingData() {
        let id = UUID()
        let existing = [id.uuidString: PlaybackProgress(position: 7, updatedAt: 1)]
        kvs.storage[ProgressSyncStore.kvsKey] = ProgressSyncStore.encode(existing)
        let fresh = ProgressSyncStore(store: kvs)
        XCTAssertEqual(fresh.progress(for: id)?.position, 7)
    }

    func testCodecRoundTrip() {
        let id = UUID().uuidString
        let value = [id: PlaybackProgress(position: 123, updatedAt: 456.5)]
        let decoded = ProgressSyncStore.decode(ProgressSyncStore.encode(value))
        XCTAssertEqual(decoded, value)
    }
}
