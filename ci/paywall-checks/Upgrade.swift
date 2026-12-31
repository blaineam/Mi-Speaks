
/// Capture-only: data made by the released build, then looked for in this one.
@MainActor
final class UpgradeSeed: XCTestCase {
    func testSeed() async throws {
        continueAfterFailure = false
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["REVIEW_STOREKIT"])
        let session = try SKTestSession(contentsOf: URL(fileURLWithPath: path))
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true

        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.buttons["reader.library"].firstMatch.waitForExistence(timeout: 60))
        // Bought inside the released app: the test runner itself may not buy for it.
        app.buttons["reader.library"].firstMatch.tap()
        let free = app.buttons["library.freeSlotsButton"].firstMatch
        XCTAssertTrue(free.waitForExistence(timeout: 20))
        free.tap()
        let buy = app.buttons.matching(NSPredicate(format: "label CONTAINS '$99.99'")).firstMatch
        XCTAssertTrue(buy.waitForExistence(timeout: 30), "the lifetime purchase is on sale")
        for _ in 0..<6 where !buy.isHittable { app.swipeUp() }
        buy.tap()
        sleep(8)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["reader.library"].firstMatch.waitForExistence(timeout: 60))
        let clear = app.buttons["reader.clear"].firstMatch
        if clear.waitForExistence(timeout: 5) { clear.tap() }
        let editor = app.textViews["SpeechEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        editor.typeText("Kept through the update. Second line.")
        let toggle = app.buttons["reader.editToggle"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        toggle.tap()
        sleep(3)
        app.buttons["reader.library"].firstMatch.tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library.row.' AND label CONTAINS 'Kept through'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the released build saved the document")
        XCTAssertFalse(app.buttons["library.freeSlotsButton"].exists, "the released build honours the lifetime purchase")
        sleep(5)
        app.terminate()
    }
}

@MainActor
final class UpgradeVerify: XCTestCase {
    func testVerify() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let library = app.buttons["reader.library"].firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: 60))
        library.tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library.row.' AND label CONTAINS 'Kept through'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the document is still there after the update")
        sleep(3)
        XCTAssertFalse(app.buttons["library.freeSlotsButton"].exists, "the earlier buyer keeps Premium")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = "upgraded"; shot.lifetime = .keepAlways; add(shot)
    }
}
