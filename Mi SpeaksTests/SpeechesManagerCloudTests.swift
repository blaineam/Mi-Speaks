//
//  SpeechesManagerCloudTests.swift
//  Mi SpeaksTests
//
//  The speeches library arrives from other devices as one plist in iCloud
//  KVS ("Mi-Speaks-Speeches"). applyCloudChange() is what runs when another
//  device changes it: remote adds, deletes and edits must land, newer
//  cross-device reading progress must win, and a corrupt payload must never
//  wipe the local library.
//

import XCTest
@testable import Mi_Speaks

@MainActor
final class SpeechesManagerCloudTests: XCTestCase {

    private static let key = "Mi-Speaks-Speeches"
    /// Stands in for iCloud KVS: what "another device" wrote.
    private var kvs: MockKeyValueStore!
    private var manager: SpeechesManager!
    private var touchedProgress: [UUID] = []

    override func setUp() async throws {
        try await super.setUp()
        kvs = MockKeyValueStore()
        manager = SpeechesManager(store: kvs)
    }

    override func tearDown() async throws {
        for id in touchedProgress { ProgressSyncStore.shared.remove(id: id) }
        manager = nil
        kvs = nil
        try await super.tearDown()
    }

    /// Simulates another device writing the library.
    private func remoteLibrary(_ speeches: [Speech]) throws {
        kvs.set(try PropertyListEncoder().encode(speeches), forKey: Self.key)
    }

    private func local(_ ids: [UUID]) -> [Speech] {
        manager.speeches.filter { ids.contains($0.id) }
    }

    func testRemoteAddsDeletesAndEditsAreApplied() throws {
        let a = Speech(length: 10), b = Speech(length: 20), c = Speech(length: 30)

        try remoteLibrary([a, b])
        manager.applyCloudChange()
        XCTAssertEqual(local([a.id, b.id, c.id]).map(\.id), [a.id, b.id])

        // Another device deleted a, edited b, and added c.
        var editedB = b
        editedB.length = 25
        editedB.playbackPosition = 12
        try remoteLibrary([editedB, c])
        manager.applyCloudChange()

        let now = local([a.id, b.id, c.id])
        XCTAssertEqual(now.map(\.id), [b.id, c.id], "a was removed remotely")
        XCTAssertEqual(now.first?.length, 25)
        XCTAssertEqual(now.first?.playbackPosition, 12)
    }

    func testACorruptPayloadNeverWipesTheLocalLibrary() throws {
        let a = Speech(length: 10), b = Speech(length: 20)
        try remoteLibrary([a, b])
        manager.applyCloudChange()
        XCTAssertEqual(local([a.id, b.id]).count, 2)

        kvs.set(Data("definitely not a plist".utf8), forKey: Self.key)
        manager.applyCloudChange()

        XCTAssertEqual(local([a.id, b.id]).map(\.id), [a.id, b.id], "the library survives a bad payload")
    }

    func testAMissingPayloadLeavesTheLibraryAlone() throws {
        let a = Speech(length: 10)
        try remoteLibrary([a])
        manager.applyCloudChange()

        kvs.set(nil, forKey: Self.key)
        manager.applyCloudChange()

        XCTAssertEqual(local([a.id]).map(\.id), [a.id])
    }

    func testNewerCrossDeviceProgressOverlaysTheLibrary() throws {
        let a = Speech(length: 1_000, playbackPosition: 10)
        touchedProgress.append(a.id)
        // The watch read further, later.
        ProgressSyncStore.shared.record(id: a.id, position: 640)

        try remoteLibrary([a])
        manager.applyCloudChange()

        XCTAssertEqual(local([a.id]).first?.playbackPosition, 640)
    }

    func testRemovingASpeechClearsItsSyncedProgress() {
        let speech = manager.add(speech: "Short body to remove.")
        manager.update(id: speech.id, playbackPosition: 7)
        XCTAssertEqual(ProgressSyncStore.shared.progress(for: speech.id)?.position, 7)

        manager.remove(id: speech.id)

        XCTAssertNil(ProgressSyncStore.shared.progress(for: speech.id),
                     "a deleted speech must not keep resurfacing its position on other devices")
        XCTAssertNil(ADadta.shared.string("Mi-Speaks-Speech-" + speech.id.uuidString), "the body is deleted too")
    }

    func testLocalChangesAreWrittenToTheSyncedLibrary() async throws {
        let speech = manager.add(speech: "Written here, read on the iPad.")
        defer { manager.remove(id: speech.id) }

        // sync() hops to the main queue; let it run.
        await Task.yield()
        let expectation = expectation(description: "synced")
        DispatchQueue.main.async { expectation.fulfill() }
        await fulfillment(of: [expectation], timeout: 5)

        let data = try XCTUnwrap(kvs.data(forKey: Self.key))
        let synced = try PropertyListDecoder().decode([Speech].self, from: data)
        XCTAssertTrue(synced.contains { $0.id == speech.id && $0.length == speech.length })
        XCTAssertGreaterThan(kvs.synchronizeCount, 0)
    }

    func testALibraryOnlyInLocalDefaultsIsMigratedToTheSyncedStore() throws {
        // Pre-iCloud installs kept the list in UserDefaults.standard.
        let legacy = Speech(length: 77)
        let key = Self.key
        let saved = UserDefaults.standard.data(forKey: key)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        UserDefaults.standard.set(try PropertyListEncoder().encode([legacy]), forKey: key)

        let fresh = MockKeyValueStore()
        let migrated = SpeechesManager(store: fresh)

        XCTAssertTrue(migrated.speeches.contains { $0.id == legacy.id })
        let pushed = try XCTUnwrap(fresh.data(forKey: key), "the local library is pushed to iCloud")
        XCTAssertEqual(try PropertyListDecoder().decode([Speech].self, from: pushed).map(\.id), [legacy.id])
    }

    func testUpdatingProgressOfAnUnknownSpeechNeverAddsOne() {
        // Free users are capped at FreeTier.savedSpeechLimit; a stray progress
        // write must not be a way to grow the library.
        let before = manager.speeches.count
        manager.update(id: UUID(), playbackPosition: 42)
        XCTAssertEqual(manager.speeches.count, before)
    }
}
