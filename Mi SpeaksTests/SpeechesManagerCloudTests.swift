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
    private let kvs = NSUbiquitousKeyValueStore.default
    private var savedLibrary: Data?
    private var manager: SpeechesManager!
    private var touchedProgress: [UUID] = []

    override func setUp() async throws {
        try await super.setUp()
        savedLibrary = kvs.data(forKey: Self.key)
        manager = SpeechesManager()
    }

    override func tearDown() async throws {
        for id in touchedProgress { ProgressSyncStore.shared.remove(id: id) }
        if let savedLibrary {
            kvs.set(savedLibrary, forKey: Self.key)
        } else {
            kvs.removeObject(forKey: Self.key)
        }
        manager = nil
        try await super.tearDown()
    }

    /// Simulates another device writing the library.
    private func remoteLibrary(_ speeches: [Speech]) throws {
        let data = try PropertyListEncoder().encode(speeches)
        kvs.set(data, forKey: Self.key)
        try XCTSkipUnless(kvs.data(forKey: Self.key) == data, "iCloud KVS is unavailable in this test host")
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

        kvs.removeObject(forKey: Self.key)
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

    func testUpdatingProgressOfAnUnknownSpeechNeverAddsOne() {
        // Free users are capped at FreeTier.savedSpeechLimit; a stray progress
        // write must not be a way to grow the library.
        let before = manager.speeches.count
        manager.update(id: UUID(), playbackPosition: 42)
        XCTAssertEqual(manager.speeches.count, before)
    }
}
