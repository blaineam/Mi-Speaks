//
//  MiSpeaksUITestsLaunchTests.swift
//  Mi SpeaksUITests
//
//  Created by Claude Code on 12/29/24.
//
//  Launch coverage, split in two on purpose.
//
//  `runsForEachTargetApplicationUIConfiguration` re-runs EVERY test in its
//  class once per UI configuration — each appearance × orientation ×
//  localization the app ships. It used to be switched on for this whole
//  file: nine tests, two of them `measure` blocks relaunching the app five or
//  more times each, so a single `ui` pass relaunched the app thousands of
//  times and never finished under Soren (the 90-minute "hang", 2026-10-05).
//  Only the launch-screen capture is worth repeating per configuration, and
//  even that is a run-from-Xcode job — Soren's UI suites skip this one class.
//  The launch behaviour checks moved to MiSpeaksLaunchBehaviourTests, which
//  runs once and is part of the gate. The `measure` blocks had no baselines,
//  so they asserted nothing; launch performance is MiSpeaksUITests'
//  testLaunchPerformance.
//

import XCTest

/// The launch screen, once per UI configuration. Skipped by Soren (see
/// soren.config.mjs, LAUNCH_TESTS) — run it from Xcode when wanted.
@MainActor
final class MiSpeaksUITestsLaunchTests: XCTestCase {

    override class var runsForEachTargetApplicationUIConfiguration: Bool {
        true
    }

    override func setUp() async throws {
        continueAfterFailure = false
    }

    override func tearDown() async throws {
        // The configurations rotate the Simulator, and its orientation
        // outlives the run: leave the shared device upright for whatever
        // suite uses it next.
        XCUIDevice.shared.orientation = .portrait
    }

    func testLaunch() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30),
                      "the app reaches the foreground (state \(app.state.rawValue))")

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Launch Screen"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

/// How the app behaves across launches — once, not per configuration.
@MainActor
final class MiSpeaksLaunchBehaviourTests: XCTestCase {

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() async throws {
        XCUIDevice.shared.orientation = .portrait
    }

    private func assertForeground(_ app: XCUIApplication, _ message: String,
                                  file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30),
                      "\(message) (state \(app.state.rawValue))", file: file, line: line)
    }

    func testLaunchMultipleTimes() throws {
        let app = XCUIApplication()
        for i in 0..<3 {
            app.launch()
            assertForeground(app, "launch \(i + 1)")
            app.terminate()
            XCTAssertTrue(app.wait(for: .notRunning, timeout: 15), "terminate \(i + 1)")
        }
    }

    func testLaunchInBothOrientations() throws {
        let app = XCUIApplication()

        XCUIDevice.shared.orientation = .portrait
        app.launch()
        assertForeground(app, "portrait launch")
        let portrait = XCTAttachment(screenshot: app.screenshot())
        portrait.name = "Portrait Launch"
        portrait.lifetime = .keepAlways
        add(portrait)
        app.terminate()

        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        assertForeground(app, "landscape launch")
        let landscape = XCTAttachment(screenshot: app.screenshot())
        landscape.name = "Landscape Launch"
        landscape.lifetime = .keepAlways
        add(landscape)
    }

    func testColdLaunch() throws {
        let app = XCUIApplication()
        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 15))

        app.launch()
        assertForeground(app, "cold launch")

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Cold Launch"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testWarmLaunch() throws {
        let app = XCUIApplication()
        app.launch()
        assertForeground(app, "first launch")
        app.terminate()

        app.launch()
        assertForeground(app, "warm launch")

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Warm Launch"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
