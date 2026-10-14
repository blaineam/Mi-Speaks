//
//  UITestModeTests.swift
//  Mi SpeaksTests
//
//  The DEBUG-only UI-test launch mode: argument parsing, the fixtures it
//  seeds, and its UserDefaults-backed iCloud KVS stand-in. The mode itself is
//  never active in this suite (no `-UITestMode` argument), so these tests
//  swap `UITestMode.arguments` and restore it afterwards.
//

import XCTest
@testable import Mi_Speaks

@MainActor
final class UITestModeTests: XCTestCase {

    private var savedArguments: [String] = []

    override func setUp() async throws {
        savedArguments = UITestMode.arguments
    }

    override func tearDown() async throws {
        UITestMode.arguments = savedArguments
    }

    func testInactiveWithoutTheLaunchArgument() {
        UITestMode.arguments = ["Mi Speaks", "-UITestPremium", "-UITestVoiceBanner", "1"]
        XCTAssertFalse(UITestMode.isActive)
        XCTAssertFalse(UITestMode.grantsPremium, "options mean nothing outside the mode")
        XCTAssertNil(UITestMode.forcedVoiceBanner)
        XCTAssertNil(UITestMode.voice)
        XCTAssertNil(UITestMode.openSpeechID)
    }

    func testTheUnitSuiteItselfIsNotInUITestMode() {
        XCTAssertFalse(UITestMode.isActive, "the hosted unit suite must use the real singletons")
    }

    func testParsesEveryOption() {
        UITestMode.arguments = [
            "Mi Speaks", "-UITestMode", "-UITestFixture", "book", "-UITestPremium",
            "-UITestStudio", "-UITestVoiceBanner", "1", "-UITestVoice", "studio",
            "-UITestOpenSpeech", UITestMode.articleID.uuidString, "-UITestKeepState",
        ]
        XCTAssertTrue(UITestMode.isActive)
        XCTAssertEqual(UITestMode.fixture, .book)
        XCTAssertTrue(UITestMode.grantsPremium)
        XCTAssertTrue(UITestMode.usesStudioStub)
        XCTAssertEqual(UITestMode.forcedVoiceBanner, true)
        XCTAssertEqual(UITestMode.voice, StudioVoice.default, "\"studio\" means the default Studio voice")
        XCTAssertEqual(UITestMode.openSpeechID, UITestMode.articleID)
        XCTAssertTrue(UITestMode.keepsState)
    }

    func testDefaultsWhenOptionsAreMissingOrMalformed() {
        UITestMode.arguments = ["Mi Speaks", "-UITestMode", "-UITestFixture", "nonsense",
                                "-UITestOpenSpeech", "not-a-uuid", "-UITestVoiceBanner", "0"]
        XCTAssertEqual(UITestMode.fixture, .default)
        XCTAssertNil(UITestMode.openSpeechID)
        XCTAssertEqual(UITestMode.forcedVoiceBanner, false)
        XCTAssertFalse(UITestMode.grantsPremium)
        XCTAssertFalse(UITestMode.usesStudioStub)
        XCTAssertFalse(UITestMode.keepsState)

        UITestMode.arguments = ["Mi Speaks", "-UITestMode", "-UITestVoice", "Samantha", "-UITestFixture"]
        XCTAssertEqual(UITestMode.voice, "Samantha")
        XCTAssertEqual(UITestMode.fixture, .default, "a flag with no value falls back")
    }

    func testFixturesSeedTheExpectedLibraries() {
        XCTAssertEqual(UITestMode.speeches(for: .empty).count, 0)
        let standard = UITestMode.speeches(for: .default)
        XCTAssertEqual(standard.map(\.id), [UITestMode.welcomeID, UITestMode.articleID])
        XCTAssertEqual(UITestMode.speeches(for: .full).count, FreeTier.savedSpeechLimit,
                       "the full fixture is exactly the free limit")
        XCTAssertEqual(UITestMode.speeches(for: .book).map(\.id), standard.map(\.id),
                       "the book is staged on top of the default library")
    }

    func testFixtureTextsParseIntoTheSentencesTheUITestsAssertOn() {
        let welcome = SentenceParser.parse(UITestMode.welcomeText).map(\.text)
        XCTAssertEqual(welcome.count, 6)
        XCTAssertEqual(welcome.first, "Welcome to Mi Speaks.")
        XCTAssertEqual(welcome.last, "That is the end.")

        let article = SentenceParser.parse(UITestMode.articleText).map(\.text)
        XCTAssertEqual(article.count, 40)
        XCTAssertEqual(article.first, "Long Article.")
    }

    func testFixtureProgressBecomesAPlaybackPosition() {
        let article = UITestMode.speeches(for: .default)[1]
        XCTAssertEqual(article.speech.playbackPercentage, 50)
        XCTAssertEqual(article.speech.length, UITestMode.articleText.count)
        XCTAssertEqual(UITestMode.speeches(for: .default)[0].speech.playbackPosition, 0)
    }

    func testDefaultsKeyValueStoreRoundTrips() {
        let suite = "MiSpeaksUITestModeTests"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DefaultsKeyValueStore(defaults: defaults)
        XCTAssertNil(store.data(forKey: "k"))
        store.set(Data([1, 2, 3]), forKey: "k")
        XCTAssertEqual(store.data(forKey: "k"), Data([1, 2, 3]))
        XCTAssertTrue(store.synchronize())
        store.set(nil, forKey: "k")
        XCTAssertNil(store.data(forKey: "k"))
    }

    func testSpeechesManagerReadsALibraryFromTheStandIn() throws {
        let suite = "MiSpeaksUITestModeTests.manager"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DefaultsKeyValueStore(defaults: defaults)
        let library = UITestMode.speeches(for: .full).map(\.speech)
        store.set(try PropertyListEncoder().encode(library), forKey: "Mi-Speaks-Speeches")
        let manager = SpeechesManager(store: store)
        XCTAssertEqual(manager.speeches.map(\.id), library.map(\.id))
        XCTAssertEqual(manager.getSpeech(id: UITestMode.articleID)?.playbackPercentage, 50)
    }

    func testStorageRootsAreUnderTheTemporaryDirectory() {
        let temp = FileManager.default.temporaryDirectory.standardizedFileURL.path
        for url in [UITestMode.storageRoot, UITestMode.documentsDirectory, UITestMode.pdfDirectory,
                    UITestMode.preparedAudioDirectory, UITestMode.studioVoicesDirectory] {
            XCTAssertTrue(url.standardizedFileURL.path.hasPrefix(temp), url.path)
        }
    }

    func testStagedPreparedAudioIsAComplePreparation() throws {
        // Staged into the real PreparedAudioStore root (the mode is inactive
        // here), under a throwaway id that is removed afterwards.
        let item = UITestMode.FixtureSpeech(id: UUID(), text: UITestMode.welcomeText, progress: 0)
        defer { PreparedAudioStore.removeAll(for: item.id) }
        UITestMode.stagePreparedAudio(for: item)
        let summary = try XCTUnwrap(PreparedAudioStore.summaries(speechID: item.id, text: item.text).first)
        XCTAssertEqual(summary.voice, StudioVoice.default)
        XCTAssertTrue(summary.isComplete)
        XCTAssertEqual(summary.total, 6)
        XCTAssertGreaterThan(summary.bytes, 0)
    }
}

final class PlayLayoutTests: XCTestCase {
    func testWideCanvasesAreWide() {
        XCTAssertTrue(PlayLayout.isWide(CGSize(width: 951, height: 669)))   // Duo inner
        XCTAssertTrue(PlayLayout.isWide(CGSize(width: 1180, height: 820)))  // iPad landscape
        XCTAssertTrue(PlayLayout.isWide(CGSize(width: 1000, height: 700)))  // Mac window
    }

    func testStackedCanvasesStayStacked() {
        XCTAssertFalse(PlayLayout.isWide(CGSize(width: 466, height: 678)))  // Duo cover
        XCTAssertFalse(PlayLayout.isWide(CGSize(width: 393, height: 852)))  // iPhone portrait
        XCTAssertFalse(PlayLayout.isWide(CGSize(width: 820, height: 1180))) // iPad portrait
        XCTAssertFalse(PlayLayout.isWide(CGSize(width: 800, height: 700)))  // near-square
        XCTAssertFalse(PlayLayout.isWide(CGSize(width: 852, height: 393)))  // phone on its side: too short
    }
}
