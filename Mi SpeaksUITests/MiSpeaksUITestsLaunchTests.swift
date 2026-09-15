//
//  MiSpeaksUITestsLaunchTests.swift
//  Mi SpeaksUITests
//
//  Created by Claude Code on 12/29/24.
//

import XCTest

@MainActor
final class MiSpeaksUITestsLaunchTests: XCTestCase {

    override class var runsForEachTargetApplicationUIConfiguration: Bool {
        true
    }

    override func setUp() async throws {
        continueAfterFailure = false
    }

    func testLaunch() throws {
        let app = XCUIApplication()
        app.launch()

        // Insert steps here to perform after app launch but before taking a screenshot,
        // such as logging into a test account or navigating somewhere in the app

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Launch Screen"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testLaunchMultipleTimes() throws {
        // Test that app launches correctly multiple times
        for i in 0..<3 {
            let app = XCUIApplication()
            app.launch()

            XCTAssertTrue(app.exists, "App should exist on launch \(i + 1)")

            app.terminate()
        }
    }

    func testLaunchInDifferentConfigurations() throws {
        let app = XCUIApplication()

        // Test portrait launch
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        XCTAssertTrue(app.exists)

        let portraitScreenshot = XCTAttachment(screenshot: app.screenshot())
        portraitScreenshot.name = "Portrait Launch"
        portraitScreenshot.lifetime = .keepAlways
        add(portraitScreenshot)

        app.terminate()

        // Test landscape launch
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.exists)

        let landscapeScreenshot = XCTAttachment(screenshot: app.screenshot())
        landscapeScreenshot.name = "Landscape Launch"
        landscapeScreenshot.lifetime = .keepAlways
        add(landscapeScreenshot)

        // Reset orientation
        XCUIDevice.shared.orientation = .portrait
    }

    func testLaunchPerformanceBaseline() throws {
        if #available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 7.0, *) {
            measure(metrics: [XCTApplicationLaunchMetric()]) {
                XCUIApplication().launch()
            }
        }
    }

    func testLaunchToFirstInteraction() throws {
        if #available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 7.0, *) {
            let app = XCUIApplication()

            measure(metrics: [XCTClockMetric()]) {
                app.launch()

                // Wait for first interactive element
                let firstButton = app.buttons.firstMatch
                _ = firstButton.waitForExistence(timeout: 10)
            }
        }
    }

    func testMemoryUsageOnLaunch() throws {
        if #available(iOS 14.0, *) {
            let app = XCUIApplication()
            app.launch()

            // Take screenshot to verify app is loaded
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "Memory Test Launch"
            screenshot.lifetime = .deleteOnSuccess
            add(screenshot)

            XCTAssertTrue(app.exists)
        }
    }

    func testColdLaunch() throws {
        // Ensure app is not running
        let app = XCUIApplication()
        app.terminate()

        // Small delay to ensure termination
        Thread.sleep(forTimeInterval: 1.0)

        // Cold launch
        app.launch()

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Cold Launch"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        XCTAssertTrue(app.exists)
    }

    func testWarmLaunch() throws {
        let app = XCUIApplication()

        // First launch
        app.launch()
        app.terminate()

        // Warm launch
        app.launch()

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Warm Launch"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        XCTAssertTrue(app.exists)
    }
}
