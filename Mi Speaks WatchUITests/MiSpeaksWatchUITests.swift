//
//  MiSpeaksWatchUITests.swift
//  Mi Speaks WatchUITests
//
//  The watch app in its DEBUG-only `-UITestMode`: the screenshot flow's
//  fictional library (no iCloud KVS, CloudKit or WatchConnectivity), muted
//  playback, and an empty-library fixture.
//

import XCTest

@MainActor
final class MiSpeaksWatchUITests: XCTestCase {

    private var app: XCUIApplication!

    private static let listenAnywhere = "AAAAAAAA-0000-0000-0000-000000000001"
    private static let slowMornings = "AAAAAAAA-0000-0000-0000-000000000002"

    override func setUp() async throws {
        continueAfterFailure = false
    }

    override func tearDown() async throws {
        app?.terminate()
        app = nil
    }

    private func launch(fixture: String = "default") {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestMode", "-UITestFixture", fixture,
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        self.app = app
    }

    private func attachTree() {
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "hierarchy"
        tree.lifetime = .keepAlways
        add(tree)
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func waitFor(_ element: XCUIElement, _ format: String, _ args: CVarArg..., timeout: TimeInterval = 10) -> Bool {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: format, argumentArray: args), object: element
        )
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    private func openPlayer(_ id: String = listenAnywhere) {
        let row = app.buttons["watch.row.\(id)"]
        XCTAssertTrue(row.waitForExistence(timeout: 20), "the library lists the demo speech")
        row.tap()
        XCTAssertTrue(app.buttons["watch.player.playPause"].waitForExistence(timeout: 15), "the player opens")
    }

    func testLibraryListsSpeechesWithProgress() throws {
        launch()
        let row = app.buttons["watch.row.\(Self.listenAnywhere)"]
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        XCTAssertTrue(row.label.contains("Listen Anywhere"), row.label)
        XCTAssertTrue(row.label.contains("10% read"), row.label)
        let second = app.buttons["watch.row.\(Self.slowMornings)"]
        XCTAssertTrue(second.label.contains("The Art of Slow Mornings"), second.label)
        XCTAssertTrue(second.label.contains("61% read"), second.label)
        XCTAssertFalse(element("watch.empty").exists)
    }

    func testEmptyLibrarySaysHowToAddSpeeches() throws {
        launch(fixture: "empty")
        XCTAssertTrue(element("watch.empty").waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["No speeches yet"].exists)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'watch.row.'")).count, 0)
    }

    func testPlayerShowsTheSpeechAndPlaysAndPauses() throws {
        launch()
        openPlayer()
        let sentence = app.staticTexts["watch.player.sentence"]
        XCTAssertTrue(sentence.waitForExistence(timeout: 10))
        XCTAssertFalse(sentence.label.isEmpty)
        let play = app.buttons["watch.player.playPause"]
        XCTAssertEqual(play.value as? String, "stopped")
        play.tap()
        XCTAssertTrue(waitFor(play, "value == %@", "playing", timeout: 30), "Play starts reading")
        play.tap()
        XCTAssertTrue(waitFor(play, "value != %@", "playing", timeout: 10), "and pauses")
    }

    func testSkipForwardAndBackMoveBetweenSentences() throws {
        launch()
        openPlayer()
        let sentence = app.staticTexts["watch.player.sentence"]
        XCTAssertTrue(sentence.waitForExistence(timeout: 10))
        let first = sentence.label
        app.buttons["watch.player.forward"].tap()
        XCTAssertTrue(waitFor(sentence, "label != %@", first), "forward moves to the next sentence")
        let second = sentence.label
        app.buttons["watch.player.back"].tap()
        XCTAssertTrue(waitFor(sentence, "label == %@", first), "back returns (was on \(second))")
    }

    func testPlaybackSettingsChangeSpeedAndVoice() throws {
        launch()
        openPlayer()
        app.buttons["watch.player.settings"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Playback"].waitForExistence(timeout: 10) ||
                      app.navigationBars["Playback"].exists, "the settings sheet opens")
        let footer = element("watch.settings.progress")
        XCTAssertTrue(footer.waitForExistence(timeout: 5))
        XCTAssertTrue(footer.label.contains("% read"), footer.label)

        // The Speed picker's row ("Speed, 1×") opens the list of speeds.
        let speedRow = app.cells.matching(NSPredicate(format: "label BEGINSWITH 'Speed'")).firstMatch
        XCTAssertTrue(speedRow.waitForExistence(timeout: 5))
        XCTAssertTrue(speedRow.label.contains("1×"), speedRow.label)
        speedRow.tap()
        // The options are a lazy list sized to the watch face; 0.75× is on it.
        let slower = app.buttons.matching(NSPredicate(format: "label == '0.75×'")).firstMatch
        if !slower.waitForExistence(timeout: 5) { attachTree() }
        XCTAssertTrue(slower.exists, "the speed options are listed")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == '1×'")).firstMatch.isSelected,
                      "the current speed is marked")
        slower.tap()
        if !waitFor(speedRow, "label CONTAINS %@", "0.75×") { attachTree() }
        XCTAssertTrue(speedRow.label.contains("0.75×"), "the chosen speed shows: \(speedRow.label)")

        let voice = app.buttons["watch.settings.voice"].firstMatch
        voice.tap()
        let all = element("watch.voices.allLanguages")
        XCTAssertTrue(all.waitForExistence(timeout: 10), "the voice list opens")
        XCTAssertTrue(app.buttons["watch.voice.default"].exists, "with the default voice first")
        XCTAssertEqual(app.buttons["watch.voice.default"].value as? String, "selected")
        // Each system voice's row names its language once All Languages is on
        // (the list is lazy, so its count says nothing).
        let systemVoice = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'watch.voice.' AND identifier != 'watch.voice.default'"
        )).firstMatch
        XCTAssertTrue(systemVoice.waitForExistence(timeout: 10), "system voices are listed")
        let languageCode = ".*[a-z]{2,3}-[A-Z]{2}.*"
        XCTAssertFalse(NSPredicate(format: "label MATCHES %@", languageCode).evaluate(with: systemVoice), systemVoice.label)
        all.tap()
        if !waitFor(systemVoice, "label MATCHES %@", languageCode) { attachTree() }
        XCTAssertTrue(NSPredicate(format: "label MATCHES %@", languageCode).evaluate(with: systemVoice),
                      "All Languages captions each voice with its language: \(systemVoice.label)")
    }

    func testSettingsDoneReturnsToThePlayer() throws {
        launch()
        openPlayer()
        app.buttons["watch.player.settings"].firstMatch.tap()
        let done = app.buttons["watch.settings.done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.buttons["watch.player.playPause"].waitForExistence(timeout: 5))
    }
}
