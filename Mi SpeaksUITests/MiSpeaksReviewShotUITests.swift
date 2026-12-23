import XCTest

/// App Review screenshot of the Ultimate Lifetime purchase: the real Miller Suite paywall (`-MiSpeaksScreenshotScene paywall`)
/// against a local StoreKit configuration (SUITE_STOREKIT, written at run time by Tools/review-shot/run-review-shot.sh with the private
/// prices; the guest build serves it through a guest-only helper under -DCAPTURE_STOREKIT). Scrolls until the lifetime card is on
/// screen and saves a PNG to REVIEW_SHOT_OUT. Run in the Hank guest only.
final class MiSpeaksReviewShotUITests: XCTestCase {
    func testUltimateLifetimeReviewScreenshot() throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        let out = try XCTUnwrap(env["REVIEW_SHOT_OUT"], "REVIEW_SHOT_OUT not set")
        let app = XCUIApplication()
        app.launchArguments = ["-MiSpeaksScreenshotScene", "paywall", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["SUITE_STOREKIT"] = env["SUITE_STOREKIT"] ?? ""
        app.launch()
        let card = app.staticTexts["Ultimate Lifetime"]
        XCTAssertTrue(card.waitForExistence(timeout: 60), "the Ultimate Lifetime card must load from the StoreKit configuration")
        let screen = app.windows.firstMatch.frame
        var swipes = 0
        while !(card.isHittable && card.frame.maxY < screen.height * 0.72) && swipes < 12 { app.swipeUp(velocity: .slow); swipes += 1 }
        sleep(2)
        XCTAssertTrue(card.isHittable)
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: out))
        app.terminate()
    }
}
