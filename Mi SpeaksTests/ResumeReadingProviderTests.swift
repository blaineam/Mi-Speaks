//
//  ResumeReadingProviderTests.swift
//  Mi SpeaksTests
//
//  The Resume Reading widget's timeline provider: the entry must carry the
//  last-read speech's title + progress % from LastReadStore and a deep link
//  back into playback. Hermetic — the provider's store read is injected with
//  an isolated UserDefaults suite (the store round-trip itself is covered by
//  LastReadStoreTests.testSaveThenLoadRoundTrips).
//

import XCTest
@testable import Mi_Speaks

@MainActor
final class ResumeReadingProviderTests: XCTestCase {

    private static let suiteName = "MiSpeaksTests.ResumeReadingProvider"
    private var defaults: UserDefaults!
    private var provider: ResumeReadingProvider!

    override func setUp() async throws {
        try await super.setUp()
        defaults = UserDefaults(suiteName: Self.suiteName)
        defaults.removePersistentDomain(forName: Self.suiteName)
        var provider = ResumeReadingProvider()
        let defaults = self.defaults!
        provider.loadInfo = { LastReadStore.load(from: defaults) }
        self.provider = provider
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: Self.suiteName)
        defaults = nil
        provider = nil
        try await super.tearDown()
    }

    private let speechID = UUID(uuidString: "BBBBBBBB-1111-2222-3333-444444444444")!

    private func saveLastRead(progress: Int = 37) {
        LastReadStore.save(
            LastReadInfo(
                speechID: speechID,
                title: "Field Notes",
                progressPercentage: progress,
                updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
            ),
            to: defaults
        )
    }

    // MARK: - Entry contents (what every timeline/snapshot carries)

    func testEntryCarriesTitleAndProgressFromStore() {
        saveLastRead(progress: 37)

        let entry = provider.currentEntry(date: Date(timeIntervalSince1970: 1_700_000_500))

        XCTAssertEqual(entry.info?.title, "Field Notes")
        XCTAssertEqual(entry.info?.progressPercentage, 37)
        XCTAssertEqual(entry.info?.speechID, speechID)
        XCTAssertEqual(entry.date, Date(timeIntervalSince1970: 1_700_000_500))
    }

    func testEntryDeepLinkOpensPlaybackOfLastReadSpeech() {
        saveLastRead()

        let entry = provider.currentEntry()

        let link = entry.deepLink
        XCTAssertEqual(link, AppRouter.deepLinkURL(for: speechID, autoplay: true))
        XCTAssertEqual(link?.scheme, AppRouter.scheme)
        XCTAssertEqual(link?.host, "speech")
        XCTAssertTrue(link?.path.contains(speechID.uuidString) ?? false)
        XCTAssertTrue(link?.query?.contains("play=1") ?? false,
                      "the widget tap must autoplay, not just open the speech")
    }

    func testEntryDeepLinkRoundTripsThroughAppRouter() {
        saveLastRead()
        let entry = provider.currentEntry()

        let routed = AppRouter().handle(url: entry.deepLink!)

        XCTAssertEqual(routed, speechID, "the app must route the widget's deep link back to the same speech")
    }

    func testEmptyStoreYieldsEmptyEntryWithoutDeepLink() {
        let entry = provider.currentEntry()
        XCTAssertNil(entry.info)
        XCTAssertNil(entry.deepLink)
    }

    func testEntryReflectsLatestSnapshotAfterProgressUpdate() {
        saveLastRead(progress: 10)
        XCTAssertEqual(provider.currentEntry().info?.progressPercentage, 10)

        saveLastRead(progress: 90)
        XCTAssertEqual(provider.currentEntry().info?.progressPercentage, 90,
                       "a reload after progress sync must show the new percentage")
    }

    func testDefaultProviderReadsRealStoreWiring() {
        // The default (uninjected) provider must read LastReadStore — this
        // pins the production wiring without touching the real app group
        // (load() tolerates a missing suite by returning nil, never crashing).
        let entry = ResumeReadingProvider().currentEntry()
        XCTAssertEqual(entry.info, LastReadStore.load())
    }

    func testPlaceholderEntryIsPresentable() {
        let placeholder = ResumeReadingEntry.placeholder
        XCTAssertNotNil(placeholder.info)
        XCTAssertFalse(placeholder.info?.title.isEmpty ?? true)
        XCTAssertNotNil(placeholder.deepLink)
    }
}
