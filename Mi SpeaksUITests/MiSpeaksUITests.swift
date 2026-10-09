//
//  MiSpeaksUITests.swift
//  Mi SpeaksUITests
//
//  Created by Claude Code on 12/29/24.
//

import XCTest

@MainActor
final class MiSpeaksUITests: MiSpeaksUITestCase {

    /// Every control on the reader carries a spoken label — VoiceOver users
    /// must never hear a bare SF Symbol name.
    func testEveryReaderControlHasASpokenLabel() throws {
        launch()
        let ids = ["reader.library", "reader.importPDF", "reader.scanText", "reader.editToggle",
                   "reader.clear", "reader.playPause", "reader.speedMenu", "reader.export",
                   "reader.voicePicker", "reader.attachPDF", "reader.help"]
        for id in ids {
            let control = button(id)
            XCTAssertTrue(control.waitForExistence(timeout: 5), "\(id) is on the reader")
            XCTAssertFalse(control.label.isEmpty, "\(id) has a label")
            XCTAssertTrue(control.isHittable, "\(id) can be tapped")
        }
        // What VoiceOver says for each icon. These used to be the SF Symbol
        // names: "Rich Text Document", "Text In A Viewfinder", "Dashboard",
        // "Voiceover Accessibility Speaker", "Question Mark In A Circle".
        let expected = [
            "reader.library": "Library", "reader.importPDF": "Import PDF",
            "reader.scanText": "Scan Text from Images", "reader.editToggle": "Edit Mode",
            "reader.clear": "Clear Text", "reader.playPause": "Play",
            "reader.speedMenu": "Playback Speed", "reader.export": "Export to audio",
            "reader.voicePicker": "Select Voice", "reader.attachPDF": "Attach the original PDF",
            "reader.help": "Help",
        ]
        for (id, label) in expected {
            XCTAssertEqual(button(id).label, label, id)
        }
    }

    func testHelpSheetOpensAndCloses() throws {
        launch()
        button("reader.help").tap()
        assertExists(app.staticTexts["Helpful Tips"], "Help opens")
        app.swipeDown(velocity: .fast)
        assertGone(app.staticTexts["Helpful Tips"], "and swipes away")
        XCTAssertTrue(button("reader.playPause").isHittable, "back on the reader")
    }

    func testLaunchPerformance() throws {
        let options = UILaunch()
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            let app = XCUIApplication()
            app.launchArguments = options.arguments
            app.launch()
        }
    }
}

/// `-UITestVoiceBanner` decides whether the device "needs" a better voice,
/// rather than whatever voices the simulator happens to have installed — the
/// banner test used to skip itself on any simulator with an Enhanced voice.
@MainActor
final class VoiceQualityUITests: MiSpeaksUITestCase {

    /// The regression guard for the blank-white-screen bug: after launch the
    /// app must be showing its own UI, not a wedged empty sheet.
    func testAppIsInteractiveAfterLaunchWithNoModalWedge() throws {
        launch(UILaunch(voiceBanner: true))
        XCTAssertTrue(
            app.staticTexts["Mi Speaks"].waitForExistence(timeout: 10),
            "the title is missing — the app launched into a blank sheet"
        )
        XCTAssertGreaterThan(
            app.buttons.count, 0,
            "no buttons are hit-testable, so something modal is covering the app"
        )
    }

    /// The banner must be an inline control in the view, not a presented
    /// sheet. Its presence here is what proves the wedge is gone: a
    /// window-locking sheet would leave nothing else hit-testable.
    func testBetterVoicesNudgeIsInlineAndDismissible() throws {
        launch(UILaunch(voiceBanner: true))
        let banner = app.buttons.containing(
            NSPredicate(format: "label CONTAINS %@", "Mi Speaks can sound better")
        ).firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 10), "a Compact-only device is nudged")
        XCTAssertTrue(
            button("reader.playPause").isHittable,
            "the transport is unreachable, so something modal is covering the app"
        )
        button("reader.voiceBanner.dismiss").tap()
        XCTAssertFalse(
            banner.waitForExistence(timeout: 2),
            "the banner should stay dismissed once the user closes it"
        )
    }

    /// The library button used to open the paywall for anyone without a
    /// subscription. It must open the library itself now, and say how much
    /// free room is left.
    func testLibraryOpensForFreeUsersAndShowsRemainingSlots() throws {
        launch()
        let libraryButton = app.buttons["Library"]
        XCTAssertTrue(libraryButton.waitForExistence(timeout: 10))
        libraryButton.tap()

        let slots = button("library.freeSlotsButton")
        XCTAssertTrue(
            slots.waitForExistence(timeout: 5),
            "the library did not open with its free-slot footer — a paywall probably opened instead"
        )
    }
}

/// The library's per-document status and management menu, with the PDF-backed
/// demo book from the UI-test fixture. Screenshots are attached for review.
@MainActor
final class LibraryManagementUITests: MiSpeaksUITestCase {

    func testLibraryShowsStatusAndManagementMenu() throws {
        launch(UILaunch(fixture: .book))

        let library = app.buttons["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 15))
        library.tap()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Storage"].exists, "Storage is reachable from the library")

        attach(app, "library")
        let row = app.buttons["library.row.\(UIFixtureID.book)"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.press(forDuration: 1.2)
        let attachPDF = app.buttons["Attach PDF…"]
        let removePDF = app.buttons["Remove PDF"]
        XCTAssertTrue(attachPDF.waitForExistence(timeout: 5) || removePDF.exists, "the menu manages the PDF")
        attach(app, "context-menu")
        app.swipeDown()
        if attachPDF.exists || removePDF.exists {
            // iOS 27 no longer dismisses a context menu on a swipe; the next
            // tap — meant for Storage — was spent closing the menu instead.
            // Tap the Library title: inside the sheet on iPad too, where a
            // tap far outside lands on the popover's dismiss region.
            app.navigationBars["Library"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        XCTAssertTrue(attachPDF.waitForNonExistence(timeout: 5) && !removePDF.exists, "the menu closes")

        app.buttons["Storage"].tap()
        XCTAssertTrue(app.navigationBars["Storage"].waitForExistence(timeout: 5))
        attach(app, "storage")
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
