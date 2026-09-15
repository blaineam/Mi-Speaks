//
//  EntitlementManagerTests.swift
//  Mi SpeaksTests
//
//  Created by Claude Code on 12/29/24.
//

import XCTest
@testable import Mi_Speaks

@MainActor
final class EntitlementManagerTests: XCTestCase {

    var entitlementManager: EntitlementManager!
    let testUserDefaults = UserDefaults(suiteName: "group.com.blaineam.Mi-Speaks.test")!

    override func setUpWithError() throws {
        entitlementManager = EntitlementManager()
        // Reset premium status for tests
        EntitlementManager.userDefaults.set(false, forKey: "hasPremium")
    }

    override func tearDownWithError() throws {
        // Reset state after tests
        EntitlementManager.userDefaults.set(false, forKey: "hasPremium")
        entitlementManager = nil
    }

    // MARK: - Initial State Tests

    func testInitialPremiumStatusIsFalse() {
        EntitlementManager.userDefaults.set(false, forKey: "hasPremium")
        let manager = EntitlementManager()

        XCTAssertFalse(manager.hasPremium)
    }

    func testUserDefaultsSuiteExists() {
        XCTAssertNotNil(EntitlementManager.userDefaults)
    }

    // MARK: - Premium Status Tests

    func testSetPremiumTrue() {
        entitlementManager.hasPremium = true

        XCTAssertTrue(entitlementManager.hasPremium)
    }

    func testSetPremiumFalse() {
        entitlementManager.hasPremium = true
        entitlementManager.hasPremium = false

        XCTAssertFalse(entitlementManager.hasPremium)
    }

    func testPremiumStatusPersists() {
        entitlementManager.hasPremium = true

        // Create a new instance
        let newManager = EntitlementManager()

        XCTAssertTrue(newManager.hasPremium)
    }

    func testPremiumStatusToggle() {
        let initial = entitlementManager.hasPremium
        entitlementManager.hasPremium = !initial

        XCTAssertNotEqual(entitlementManager.hasPremium, initial)
    }

    // MARK: - UserDefaults Key Tests

    func testUserDefaultsKey() {
        entitlementManager.hasPremium = true

        let storedValue = EntitlementManager.userDefaults.bool(forKey: "hasPremium")
        XCTAssertTrue(storedValue)
    }

    func testUserDefaultsReset() {
        entitlementManager.hasPremium = true
        EntitlementManager.userDefaults.set(false, forKey: "hasPremium")

        // Recreate to pick up new value
        let newManager = EntitlementManager()
        XCTAssertFalse(newManager.hasPremium)
    }

    // MARK: - Observable Tests

    func testEntitlementManagerIsObservable() {
        // Verify the class conforms to ObservableObject
        XCTAssertNotNil(entitlementManager.objectWillChange)
    }

    // MARK: - Multiple Instance Tests

    func testMultipleInstancesShareState() {
        let manager1 = EntitlementManager()
        let manager2 = EntitlementManager()

        manager1.hasPremium = true

        // Both should reflect the same state after re-reading
        // Note: AppStorage is bound to UserDefaults, so changes propagate
        XCTAssertTrue(EntitlementManager.userDefaults.bool(forKey: "hasPremium"))
        XCTAssertTrue(manager2.hasPremium)
    }

    // MARK: - Edge Cases

    func testRapidToggle() {
        for i in 0..<10 {
            entitlementManager.hasPremium = (i % 2 == 0)
        }

        // Final state should be false (9 is odd)
        XCTAssertFalse(entitlementManager.hasPremium)
    }
}

// MARK: - Free tier

/// The free tier used to be a 255-character cap, which meant an imported book
/// arrived as two sentences. These cover what replaced it: unlimited length,
/// a small saved library.
@MainActor
final class FreeTierTests: XCTestCase {

    func testPremiumSavesWithoutLimit() {
        XCTAssertTrue(FreeTier.canSaveSpeech(currentCount: 0, hasPremium: true))
        XCTAssertTrue(FreeTier.canSaveSpeech(currentCount: 5_000, hasPremium: true))
        XCTAssertNil(
            FreeTier.remainingSpeechSlots(currentCount: 5_000, hasPremium: true),
            "premium has no slot counter to show"
        )
    }

    func testFreeSavesUpToTheLimitThenStops() {
        for count in 0..<FreeTier.savedSpeechLimit {
            XCTAssertTrue(
                FreeTier.canSaveSpeech(currentCount: count, hasPremium: false),
                "free should still have room at \(count)"
            )
        }
        XCTAssertFalse(
            FreeTier.canSaveSpeech(
                currentCount: FreeTier.savedSpeechLimit, hasPremium: false
            ),
            "the limit is exclusive — a full library cannot take another"
        )
    }

    func testRemainingSlotsCountsDownAndFloorsAtZero() {
        XCTAssertEqual(
            FreeTier.remainingSpeechSlots(currentCount: 0, hasPremium: false),
            FreeTier.savedSpeechLimit
        )
        XCTAssertEqual(
            FreeTier.remainingSpeechSlots(
                currentCount: FreeTier.savedSpeechLimit, hasPremium: false
            ),
            0
        )
        XCTAssertEqual(
            FreeTier.remainingSpeechSlots(
                currentCount: FreeTier.savedSpeechLimit + 9, hasPremium: false
            ),
            0,
            "a library that shrank its limit must never report negative slots"
        )
    }

    func testFreeTierLimitLeavesRoomToActuallyLiveInTheApp() {
        XCTAssertGreaterThanOrEqual(
            FreeTier.savedSpeechLimit, 3,
            "fewer than a book plus a couple of articles is not a trial, it is a wall"
        )
    }
}
