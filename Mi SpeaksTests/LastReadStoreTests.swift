//
//  LastReadStoreTests.swift
//  Mi SpeaksTests
//
//  Hermetic: uses an isolated UserDefaults suite (wiped in setUp/tearDown) —
//  never touches the real app group.
//

import XCTest
@testable import Mi_Speaks

@MainActor
final class LastReadStoreTests: XCTestCase {

    private static let suiteName = "MiSpeaksTests.LastReadStore"
    private var defaults: UserDefaults!

    override func setUp() async throws {
        try await super.setUp()
        defaults = UserDefaults(suiteName: Self.suiteName)
        defaults.removePersistentDomain(forName: Self.suiteName)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: Self.suiteName)
        defaults = nil
        try await super.tearDown()
    }

    private func makeInfo(progress: Int = 42) -> LastReadInfo {
        return LastReadInfo(
            speechID: UUID(uuidString: "AAAAAAAA-1111-2222-3333-444444444444")!,
            title: "Field Notes",
            progressPercentage: progress,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }

    func testSaveThenLoadRoundTrips() {
        let info = makeInfo()
        LastReadStore.save(info, to: defaults)
        XCTAssertEqual(LastReadStore.load(from: defaults), info)
    }

    func testLoadReturnsNilWhenNothingSaved() {
        XCTAssertNil(LastReadStore.load(from: defaults))
    }

    func testLoadReturnsNilForCorruptData() {
        defaults.set(Data("not json".utf8), forKey: LastReadStore.key)
        XCTAssertNil(LastReadStore.load(from: defaults))
    }

    func testSaveOverwritesPreviousSnapshot() {
        LastReadStore.save(makeInfo(progress: 10), to: defaults)
        LastReadStore.save(makeInfo(progress: 90), to: defaults)
        XCTAssertEqual(LastReadStore.load(from: defaults)?.progressPercentage, 90)
    }

    func testClearRemovesSnapshot() {
        LastReadStore.save(makeInfo(), to: defaults)
        LastReadStore.clear(in: defaults)
        XCTAssertNil(LastReadStore.load(from: defaults))
    }

    // MARK: - Read-along word highlight (widget contract)

    func testCurrentWordRangeRoundTrips() {
        let info = LastReadInfo(
            speechID: UUID(),
            title: "T",
            progressPercentage: 5,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            isPlaying: true,
            currentSentence: "Mi Speaks reads anything aloud.",
            currentWordRange: NSRange(location: 3, length: 6) // "Speaks"
        )
        LastReadStore.save(info, to: defaults)
        let loaded = LastReadStore.load(from: defaults)
        XCTAssertEqual(loaded?.currentWordRange, NSRange(location: 3, length: 6),
                       "the widget read-along highlight range must survive encode/decode")
    }

    func testCurrentWordRangeRejectsOutOfBoundsRange() {
        // A stale range that runs past the (shorter) sentence must resolve to
        // nil so the widget falls back to a plain sentence instead of crashing.
        let info = LastReadInfo(
            speechID: UUID(),
            title: "T",
            progressPercentage: 5,
            updatedAt: Date(),
            isPlaying: true,
            currentSentence: "Short.",
            currentWordRange: NSRange(location: 4, length: 50)
        )
        XCTAssertNil(info.currentWordRange,
                     "an out-of-bounds word range must be rejected, never handed to the widget")
    }

    func testCurrentWordRangeNilWithoutSentence() {
        let info = LastReadInfo(
            speechID: UUID(),
            title: "T",
            progressPercentage: 0,
            updatedAt: Date(),
            isPlaying: false,
            currentSentence: nil,
            currentWordRange: NSRange(location: 0, length: 2)
        )
        XCTAssertNil(info.currentWordRange)
    }
}
