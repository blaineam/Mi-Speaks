//
//  LastReadStoreTests.swift
//  Mi SpeaksTests
//
//  Hermetic: uses an isolated UserDefaults suite (wiped in setUp/tearDown) —
//  never touches the real app group.
//

import XCTest
@testable import Mi_Speaks

final class LastReadStoreTests: XCTestCase {

    private static let suiteName = "MiSpeaksTests.LastReadStore"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: Self.suiteName)
        defaults.removePersistentDomain(forName: Self.suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: Self.suiteName)
        defaults = nil
        super.tearDown()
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
}
