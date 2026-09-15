//
//  WidgetBridgeTests.swift
//  Mi SpeaksTests
//
//  WidgetBridge.updateLastRead is the app-side write path for the Resume
//  Reading widget: it persists the last-read snapshot and reloads the widget
//  timeline, but only when something the widget actually renders changed
//  (the "visible-change guard"). These tests pin that guard against an
//  isolated UserDefaults suite (injected via `store:`) so churn never
//  reaches WidgetKit's reload budget. The provider/entry/deep-link behaviour
//  is covered by ResumeReadingProviderTests; the store round-trip by
//  LastReadStoreTests.
//

import XCTest
@testable import Mi_Speaks

@MainActor
final class WidgetBridgeTests: XCTestCase {

    private static let suiteName = "MiSpeaksTests.WidgetBridge"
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

    private let speechID = UUID(uuidString: "CCCCCCCC-1111-2222-3333-444444444444")!

    private func update(
        progress: Int = 25,
        title: String = "Moby Dick",
        isPlaying: Bool = false,
        sentence: String? = nil,
        wordRange: NSRange? = nil
    ) -> Bool {
        WidgetBridge.updateLastRead(
            speechID: speechID,
            title: title,
            progressPercentage: progress,
            isPlaying: isPlaying,
            currentSentence: sentence,
            currentWordRange: wordRange,
            store: defaults
        )
    }

    // MARK: - First write always persists

    func testFirstUpdatePersistsSnapshotAndReportsChange() {
        XCTAssertTrue(update(progress: 25), "the first write must always push")

        let saved = LastReadStore.load(from: defaults)
        XCTAssertEqual(saved?.speechID, speechID)
        XCTAssertEqual(saved?.title, "Moby Dick")
        XCTAssertEqual(saved?.progressPercentage, 25)
    }

    // MARK: - Visible-change guard

    func testIdenticalUpdateIsSuppressed() {
        XCTAssertTrue(update(progress: 25))
        XCTAssertFalse(update(progress: 25),
                       "an unchanged snapshot must not reload the widget")
    }

    func testProgressChangePushes() {
        XCTAssertTrue(update(progress: 25))
        XCTAssertTrue(update(progress: 26),
                      "a whole-percent change is visible and must push")
        XCTAssertEqual(LastReadStore.load(from: defaults)?.progressPercentage, 26)
    }

    func testTitleChangePushes() {
        XCTAssertTrue(update(title: "Moby Dick"))
        XCTAssertTrue(update(title: "The Whale"))
        XCTAssertEqual(LastReadStore.load(from: defaults)?.title, "The Whale")
    }

    func testTogglingPlaybackPushes() {
        XCTAssertTrue(update(isPlaying: false))
        XCTAssertTrue(update(isPlaying: true, sentence: "Call me Ishmael."),
                      "entering read-along is a visible change")
        XCTAssertEqual(LastReadStore.load(from: defaults)?.isPlaying, true)
        XCTAssertEqual(LastReadStore.load(from: defaults)?.currentSentence, "Call me Ishmael.")
    }

    func testSentenceChangeWhilePlayingPushes() {
        XCTAssertTrue(update(isPlaying: true, sentence: "Call me Ishmael."))
        XCTAssertTrue(update(isPlaying: true, sentence: "Some years ago."),
                      "advancing to the next sentence is visible")
    }

    func testWordRangeChangeWhilePlayingPushes() {
        let s = "Call me Ishmael."
        XCTAssertTrue(update(isPlaying: true, sentence: s, wordRange: NSRange(location: 0, length: 4)))
        XCTAssertTrue(update(isPlaying: true, sentence: s, wordRange: NSRange(location: 5, length: 2)),
                      "the moving word highlight is visible read-along state")
    }

    // MARK: - Idle snapshots drop read-along fields

    func testIdleSnapshotClearsSentenceAndWordRange() {
        // While paused, the read-along payload must not be persisted even if
        // callers pass it — the widget's idle face shows title + progress only.
        XCTAssertTrue(update(isPlaying: false, sentence: "ignored", wordRange: NSRange(location: 0, length: 3)))

        let saved = LastReadStore.load(from: defaults)
        XCTAssertNil(saved?.currentSentence)
        XCTAssertNil(saved?.currentWordRange)
        XCTAssertEqual(saved?.isReadingAlong, false)
    }

    // MARK: - donateRelevance boundaries (pure branch coverage, no crash)

    func testDonateRelevanceHandlesFullRangeWithoutCrashing() {
        // 0 and 100 take the "clear relevance" branch; 1–99 the "donate"
        // branch. The Task is fire-and-forget against RelevantIntentManager;
        // this just pins that every percentage is handled without trapping.
        for p in [0, 1, 50, 99, 100] {
            WidgetBridge.donateRelevance(progressPercentage: p)
        }
    }

    func testRelevanceWindowIsFourHours() {
        XCTAssertEqual(WidgetBridge.relevanceWindow, 4 * 60 * 60)
    }
}
