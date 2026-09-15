//
//  AppStoreRatingManagerTests.swift
//  Mi SpeaksTests
//
//  Created by Claude Code on 12/29/24.
//

import XCTest
@testable import Mi_Speaks

@MainActor
final class AppStoreRatingManagerTests: XCTestCase {

    var ratingManager: AppStoreRatingManager!

    // UserDefaults keys (matching the private keys in AppStoreRatingManager)
    let firstLaunchDateKey = "AppStoreRating_FirstLaunchDate"
    let launchCountKey = "AppStoreRating_LaunchCount"
    let significantActionCountKey = "AppStoreRating_SignificantActionCount"
    let hasRequestedReviewKey = "AppStoreRating_HasRequestedReview"
    let lastReviewRequestDateKey = "AppStoreRating_LastReviewRequestDate"

    override func setUpWithError() throws {
        ratingManager = AppStoreRatingManager.shared
        ratingManager.resetForTesting()
    }

    override func tearDownWithError() throws {
        ratingManager.resetForTesting()
    }

    // MARK: - Singleton Tests

    func testSharedInstanceExists() {
        XCTAssertNotNil(AppStoreRatingManager.shared)
    }

    func testSharedInstanceIsSame() {
        let instance1 = AppStoreRatingManager.shared
        let instance2 = AppStoreRatingManager.shared

        XCTAssertTrue(instance1 === instance2)
    }

    // MARK: - Launch Count Tests

    func testIncrementLaunchCount() {
        let initialCount = UserDefaults.standard.integer(forKey: launchCountKey)

        ratingManager.incrementLaunchCount()

        let newCount = UserDefaults.standard.integer(forKey: launchCountKey)
        XCTAssertEqual(newCount, initialCount + 1)
    }

    func testMultipleLaunchIncrements() {
        ratingManager.resetForTesting()

        for _ in 0..<5 {
            ratingManager.incrementLaunchCount()
        }

        let count = UserDefaults.standard.integer(forKey: launchCountKey)
        XCTAssertEqual(count, 5)
    }

    func testLaunchCountStartsAtZero() {
        ratingManager.resetForTesting()

        let count = UserDefaults.standard.integer(forKey: launchCountKey)
        XCTAssertEqual(count, 0)
    }

    // MARK: - Significant Action Count Tests

    func testIncrementSignificantActionCount() {
        let initialCount = UserDefaults.standard.integer(forKey: significantActionCountKey)

        ratingManager.incrementSignificantActionCount()

        let newCount = UserDefaults.standard.integer(forKey: significantActionCountKey)
        XCTAssertEqual(newCount, initialCount + 1)
    }

    func testMultipleSignificantActionIncrements() {
        ratingManager.resetForTesting()

        for _ in 0..<3 {
            ratingManager.incrementSignificantActionCount()
        }

        let count = UserDefaults.standard.integer(forKey: significantActionCountKey)
        XCTAssertEqual(count, 3)
    }

    func testSignificantActionCountStartsAtZero() {
        ratingManager.resetForTesting()

        let count = UserDefaults.standard.integer(forKey: significantActionCountKey)
        XCTAssertEqual(count, 0)
    }

    // MARK: - First Launch Date Tests

    func testFirstLaunchDateIsSet() {
        ratingManager.resetForTesting()

        let date = UserDefaults.standard.object(forKey: firstLaunchDateKey) as? Date
        XCTAssertNotNil(date)
    }

    func testFirstLaunchDateDoesNotChange() {
        ratingManager.resetForTesting()

        let firstDate = UserDefaults.standard.object(forKey: firstLaunchDateKey) as? Date

        // Simulate time passing and another launch
        Thread.sleep(forTimeInterval: 0.1)
        ratingManager.incrementLaunchCount()

        let secondDate = UserDefaults.standard.object(forKey: firstLaunchDateKey) as? Date

        XCTAssertEqual(firstDate, secondDate)
    }

    // MARK: - Reset Tests

    func testResetClearsLaunchCount() {
        for _ in 0..<5 {
            ratingManager.incrementLaunchCount()
        }

        ratingManager.resetForTesting()

        let count = UserDefaults.standard.integer(forKey: launchCountKey)
        XCTAssertEqual(count, 0)
    }

    func testResetClearsSignificantActionCount() {
        for _ in 0..<3 {
            ratingManager.incrementSignificantActionCount()
        }

        ratingManager.resetForTesting()

        let count = UserDefaults.standard.integer(forKey: significantActionCountKey)
        XCTAssertEqual(count, 0)
    }

    func testResetClearsHasRequestedReview() {
        UserDefaults.standard.set(true, forKey: hasRequestedReviewKey)

        ratingManager.resetForTesting()

        let hasRequested = UserDefaults.standard.bool(forKey: hasRequestedReviewKey)
        XCTAssertFalse(hasRequested)
    }

    func testResetSetsNewFirstLaunchDate() {
        let originalDate = UserDefaults.standard.object(forKey: firstLaunchDateKey) as? Date

        Thread.sleep(forTimeInterval: 0.1)
        ratingManager.resetForTesting()

        let newDate = UserDefaults.standard.object(forKey: firstLaunchDateKey) as? Date

        XCTAssertNotNil(newDate)
        // New date should be equal to or after original
        if let orig = originalDate, let new = newDate {
            XCTAssertGreaterThanOrEqual(new, orig)
        }
    }

    // MARK: - Review Request Conditions Tests

    func testReviewNotRequestedWhenLaunchCountLow() {
        ratingManager.resetForTesting()

        // Only a few launches
        for _ in 0..<5 {
            ratingManager.incrementLaunchCount()
        }
        for _ in 0..<5 {
            ratingManager.incrementSignificantActionCount()
        }

        ratingManager.requestReviewIfAppropriate()

        // Should not have requested (launch count too low)
        let hasRequested = UserDefaults.standard.bool(forKey: hasRequestedReviewKey)
        XCTAssertFalse(hasRequested)
    }

    func testReviewNotRequestedWhenDaysTooFew() {
        ratingManager.resetForTesting()

        // Enough launches and actions
        for _ in 0..<15 {
            ratingManager.incrementLaunchCount()
        }
        for _ in 0..<5 {
            ratingManager.incrementSignificantActionCount()
        }

        // But first launch was today (not 7 days ago)
        ratingManager.requestReviewIfAppropriate()

        // Should not have requested (days too few)
        let hasRequested = UserDefaults.standard.bool(forKey: hasRequestedReviewKey)
        XCTAssertFalse(hasRequested)
    }

    func testReviewNotRequestedWhenActionCountLow() {
        ratingManager.resetForTesting()

        // Enough launches
        for _ in 0..<15 {
            ratingManager.incrementLaunchCount()
        }

        // Set first launch to 10 days ago
        let tenDaysAgo = Calendar.current.date(byAdding: .day, value: -10, to: Date())
        UserDefaults.standard.set(tenDaysAgo, forKey: firstLaunchDateKey)

        // But not enough significant actions
        ratingManager.incrementSignificantActionCount()

        ratingManager.requestReviewIfAppropriate()

        // Should not have requested (action count too low)
        let hasRequested = UserDefaults.standard.bool(forKey: hasRequestedReviewKey)
        XCTAssertFalse(hasRequested)
    }

    func testReviewNotRequestedTwice() {
        ratingManager.resetForTesting()

        // Set up all conditions to be met
        for _ in 0..<15 {
            ratingManager.incrementLaunchCount()
        }
        for _ in 0..<5 {
            ratingManager.incrementSignificantActionCount()
        }
        let tenDaysAgo = Calendar.current.date(byAdding: .day, value: -10, to: Date())
        UserDefaults.standard.set(tenDaysAgo, forKey: firstLaunchDateKey)

        // First request should set the flag
        ratingManager.requestReviewIfAppropriate()
        let hasRequestedFirst = UserDefaults.standard.bool(forKey: hasRequestedReviewKey)
        XCTAssertTrue(hasRequestedFirst)

        // Store the first request date
        let firstRequestDate = UserDefaults.standard.object(forKey: lastReviewRequestDateKey) as? Date

        // Try to request again
        Thread.sleep(forTimeInterval: 0.1)
        ratingManager.requestReviewIfAppropriate()

        // Date should not have changed (request was skipped)
        let secondRequestDate = UserDefaults.standard.object(forKey: lastReviewRequestDateKey) as? Date
        XCTAssertEqual(firstRequestDate, secondRequestDate)
    }

    // MARK: - Integration Tests

    func testFullFlow() {
        ratingManager.resetForTesting()

        // Simulate app usage over time
        for _ in 0..<15 {
            ratingManager.incrementLaunchCount()
        }

        // Simulate significant actions
        for _ in 0..<5 {
            ratingManager.incrementSignificantActionCount()
        }

        // Simulate time passing
        let tenDaysAgo = Calendar.current.date(byAdding: .day, value: -10, to: Date())
        UserDefaults.standard.set(tenDaysAgo, forKey: firstLaunchDateKey)

        // Now request should succeed
        ratingManager.requestReviewIfAppropriate()

        let hasRequested = UserDefaults.standard.bool(forKey: hasRequestedReviewKey)
        XCTAssertTrue(hasRequested)
    }

    func testLastReviewRequestDateIsSet() {
        ratingManager.resetForTesting()

        // Meet all conditions
        for _ in 0..<15 {
            ratingManager.incrementLaunchCount()
        }
        for _ in 0..<5 {
            ratingManager.incrementSignificantActionCount()
        }
        let tenDaysAgo = Calendar.current.date(byAdding: .day, value: -10, to: Date())
        UserDefaults.standard.set(tenDaysAgo, forKey: firstLaunchDateKey)

        ratingManager.requestReviewIfAppropriate()

        let lastRequestDate = UserDefaults.standard.object(forKey: lastReviewRequestDateKey) as? Date
        XCTAssertNotNil(lastRequestDate)
    }
}
