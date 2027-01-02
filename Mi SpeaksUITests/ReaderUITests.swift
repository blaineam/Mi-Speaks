//
//  ReaderUITests.swift
//  Mi SpeaksUITests
//
//  The main reader: sentence display, the transport, scrubbing, the editor
//  and the speed menu.
//

import XCTest

@MainActor
final class ReaderUITests: MiSpeaksUITestCase {

    func testReaderOpensOnTheFirstSentenceOfTheRestoredSpeech() throws {
        launch()
        assertExists(app.staticTexts["Welcome to Mi Speaks."], "the first sentence of the restored speech is shown")
        XCTAssertTrue(app.staticTexts["Press play to begin."].exists, "later sentences are listed too")
        XCTAssertEqual(sentenceLabel.label, "Sentence 1")
        XCTAssertEqual(percentLabel.label, "0%")
        XCTAssertEqual(button("reader.playPause").value as? String, "stopped")
        XCTAssertEqual(button("reader.editToggle").value as? String, "reading")
        XCTAssertEqual(button("reader.speedMenu").value as? String, "1x")
        XCTAssertTrue(text("reader.title").exists, "portrait shows the logo header")
        // A saved speech without a PDF offers to attach one; no page view yet.
        XCTAssertTrue(button("reader.attachPDF").exists)
        XCTAssertFalse(button("reader.pageViewToggle").exists)
        XCTAssertFalse(button("reader.chapters").exists)
    }

    func testPlayReadsThroughTheSentencesAndStopReturnsToIdle() throws {
        launch()
        let play = button("reader.playPause")
        play.tap()
        assertWait(play, "value == %@", "playing", timeout: 20, "Play starts the synthesizer")
        XCTAssertFalse(button("reader.speedMenu").exists, "speed is locked while speaking")
        XCTAssertFalse(button("reader.export").exists, "export is hidden while speaking")
        XCTAssertFalse(app.sliders["reader.slider"].isEnabled, "the slider is locked while speaking")
        assertWait(sentenceLabel, "label != %@", "Sentence 1", timeout: 40, "playback moves on to the next sentence")

        play.tap()
        assertWait(play, "value == %@", "stopped", timeout: 10, "tapping again stops")
        assertExists(button("reader.speedMenu"), "the speed menu comes back once stopped")
        XCTAssertTrue(app.sliders["reader.slider"].isEnabled)
        XCTAssertGreaterThan(sentenceNumber(), 1, "stopping keeps the place")
    }

    func testPlaybackRunsToTheEndOfAShortDocument() throws {
        launch()
        let play = button("reader.playPause")
        play.tap()
        assertWait(play, "value == %@", "playing", timeout: 20)
        assertWait(play, "value == %@", "stopped", timeout: 90, "a six-sentence document plays to its end and stops")
    }

    func testScrubbingTheSliderMovesTheReader() throws {
        launch(UILaunch(openSpeech: UIFixtureID.article))
        assertWait(percentLabel, "label == %@", "50%", "the article opens where it was left")
        assertArticleSentenceMatchesCaption()
        let start = sentenceNumber()
        XCTAssertTrue((19...22).contains(start), "halfway through 40 sentences, got \(start)")

        app.sliders["reader.slider"].adjust(toNormalizedSliderPosition: 0.1)
        assertWait(sentenceLabel, "label != %@", "Sentence \(start)", "scrubbing moves the sentence (percent now \(percentLabel.label))")
        XCTAssertLessThan(sentenceNumber(), start)
        XCTAssertLessThan(percent(), 30)

        // adjust(toNormalizedSliderPosition:) lands near, not on, the target
        // (0.9 has read 88–92%), so assert the region, not a digit.
        let low = sentenceNumber()
        app.sliders["reader.slider"].adjust(toNormalizedSliderPosition: 0.9)
        assertWait(sentenceLabel, "label != %@", "Sentence \(low)", "scrubbing forward moves the sentence")
        XCTAssertTrue((75...100).contains(percent()), percentLabel.label)
        XCTAssertGreaterThan(sentenceNumber(), 30)
        assertArticleSentenceMatchesCaption()
    }

    func testEditToggleSwitchesBetweenReaderAndEditor() throws {
        launch()
        let toggle = button("reader.editToggle")
        toggle.tap()
        let editor = app.textViews["SpeechEditor"]
        assertExists(editor, "the editor opens")
        assertWait(toggle, "value == %@", "editing")
        XCTAssertTrue((editor.value as? String)?.hasPrefix("Welcome to Mi Speaks.") == true,
                      "the editor holds the document's text")
        XCTAssertFalse(sentenceLabel.exists, "the reader's caption is hidden while editing")

        toggle.tap()
        assertGone(editor, "back to the reader")
        assertExists(app.staticTexts["Welcome to Mi Speaks."])
        XCTAssertEqual(toggle.value as? String, "reading")
    }

    func testTappingASentenceOpensTheEditor() throws {
        launch()
        let sentence = app.staticTexts["Here is the second one."]
        assertExists(sentence)
        sentence.tap()
        assertExists(app.textViews["SpeechEditor"], "tapping a sentence while stopped opens the editor")
        XCTAssertEqual(button("reader.editToggle").value as? String, "editing")
    }

    func testClearThenTypingStartsANewDocument() throws {
        launch()
        button("reader.clear").tap()
        let editor = app.textViews["SpeechEditor"]
        assertExists(editor)
        XCTAssertTrue(((editor.value as? String) ?? "").isEmpty, "Clear empties the document")
        XCTAssertFalse(button("reader.editToggle").exists, "nothing to read, so no reader toggle")

        editor.tap()
        editor.typeText("Typed first line. And a second one.")
        let toggle = button("reader.editToggle")
        assertExists(toggle, "the toggle returns once there is text")
        toggle.tap()
        assertExists(app.staticTexts["Typed first line."], "the reader shows what was typed")
        XCTAssertTrue(app.staticTexts["And a second one."].exists)
        // The reader picks up where the cursor was: the end of what was typed.
        XCTAssertEqual(sentenceLabel.label, "Sentence 2")
    }

    func testLandscapeSwapsTheHeaderForACompactLogo() throws {
        launch()
        XCTAssertTrue(text("reader.title").exists)
        XCUIDevice.shared.orientation = .landscapeLeft
        if isPad {
            // An iPad on its side is still regular height: the header stays.
            assertExists(text("reader.title"))
            XCTAssertFalse(app.images["reader.compactLogo"].exists)
        } else {
            assertExists(app.images["reader.compactLogo"], "landscape shows the small mark")
            assertGone(text("reader.title"), "and drops the large header")
        }
        XCTAssertTrue(button("reader.playPause").isHittable, "the transport stays reachable")
        XCUIDevice.shared.orientation = .portrait
        assertExists(text("reader.title"), "portrait brings the header back")
        XCTAssertFalse(app.images["reader.compactLogo"].exists)
    }
}

@MainActor
final class PlansButtonUITests: MiSpeaksUITestCase {

    func testThePlansButtonOpensThePlansAndStaysOutOfTheControls() throws {
        launch()
        let plans = button("SuitePlansButton")
        assertExists(plans, "a free user sees the way to the plans")
        XCTAssertLessThan(plans.frame.maxY, button("reader.playPause").frame.minY, "never among the playback controls")
        XCTAssertLessThanOrEqual(plans.frame.maxY, button("reader.library").frame.minY, "up with the title")
        plans.tap()
        assertExists(paywall, timeout: 15, "the button opens the plans")
        button("SuiteShowcaseClose").tap()
        assertGone(paywall)
    }

    func testAPremiumUserKeepsASmallWayToThePlans() throws {
        launch(UILaunch(premium: true))
        assertExists(button("SuitePlansButton"))
    }
}

/// The plans screen as someone with Premium sees it, and as someone without, in both appearances.
@MainActor
final class MemberScreenUITests: MiSpeaksUITestCase {

    private var dark = false
    private var noPrices = false

    private func openPlans(suiteMember: Bool, premium: Bool) {
        let app = XCUIApplication()
        app.launchArguments = UILaunch(premium: premium).arguments + (suiteMember ? ["-MISPEAKS_SUITE_FORCE_PRO"] : [])
            + (dark ? ["-UITestDark"] : []) + (noPrices ? ["-UITestNoPrices"] : [])
        app.launch()
        self.app = app
        assertExists(button("SuitePlansButton"), timeout: 30, "the way to the plans")
        button("SuitePlansButton").tap()
        assertExists(paywall, timeout: 15, "everyone gets the showcase, members too")
    }

    private func keep(_ name: String) {
        Thread.sleep(forTimeInterval: 3)   // pictures and prices arrive after the headline
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let folder = URL(fileURLWithPath: "/tmp/mispeaks-member-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: folder.appendingPathComponent("\(isPad ? "ipad" : "iphone")-\(name).png"))
    }

    private func check(dark: Bool, _ look: String) {
        self.dark = dark

        openPlans(suiteMember: true, premium: true)
        assertExists(element("premium.owned"), "a Suite member is thanked")
        assertExists(element("premium.suite.status"), "and told the Suite is why")
        assertExists(element("premium.suite.manage"))
        XCTAssertFalse(element("SuiteOffer.Mi_Speaks.Premium_Yearly").exists, "the app's own plans are not sold to a member")
        XCTAssertFalse(element("SuiteOffer.Mi_Speaks.Premium_Lifetime").exists)
        keep("suite-member-\(look)")
        button("premium.done").tap()
        assertGone(paywall)
        app.terminate()

        openPlans(suiteMember: false, premium: true)
        assertExists(element("premium.owned"), "someone who bought Premium here is thanked")
        XCTAssertFalse(element("premium.suite.status").exists, "no Suite claimed for them")
        XCTAssertFalse(element("SuiteOffer.Mi_Speaks.Premium_Yearly").exists)
        keep("bought-here-\(look)")
        app.terminate()

        openPlans(suiteMember: false, premium: false)
        XCTAssertFalse(element("premium.owned").exists, "no thank-you card without Premium")
        XCTAssertFalse(element("premium.done").exists)
        keep("free-\(look)")
        app.terminate()
    }

    /// Someone with a plan is never shown a price error or asked to try again, with the App Store out of reach.
    func testOnlySomeoneWithoutAPlanHearsThatPricesAreMissing() throws {
        noPrices = true

        openPlans(suiteMember: false, premium: false)
        // The screen gives the App Store 12 seconds before it calls the prices missing.
        assertExists(element("SuiteShowcaseMessage"), timeout: 30, "a free user hears that prices are missing")
        assertWait(button("SuiteShowcaseBuy"), "label == %@", "Try again", timeout: 30, "and is offered another try")
        app.terminate()

        for suiteMember in [true, false] {
            openPlans(suiteMember: suiteMember, premium: true)
            Thread.sleep(forTimeInterval: 15)
            XCTAssertFalse(element("SuiteShowcaseMessage").exists, "no price error for a member")
            XCTAssertFalse(element("SuiteShowcaseRetry").exists, "and nothing to retry")
            XCTAssertNotEqual(button("SuiteShowcaseBuy").label, "Try again")
            app.terminate()
        }
    }

    func testMembersAndOthersGetTheShowcaseInLight() throws { check(dark: false, "light") }
    func testMembersAndOthersGetTheShowcaseInDark() throws { check(dark: true, "dark") }
}

@MainActor
final class SpeedMenuUITests: MiSpeaksUITestCase {

    func testFreeUsersAreOfferedPremiumForOtherSpeeds() throws {
        launch()
        button("reader.speedMenu").tap()
        let half = app.buttons["0.5x"]
        assertExists(half, "the speed menu lists its speeds")
        XCTAssertTrue(app.buttons["Turbo (1.25x)"].exists)
        choose(half)
        assertExists(paywall, timeout: 15, "a premium speed opens the paywall")
        dismissSheet(doneButton: button("SuiteShowcaseClose"))
        assertGone(paywall)
        XCTAssertEqual(button("reader.speedMenu").value as? String, "1x", "the speed did not change")
    }

    func testPremiumSpeedsAndTurbo() throws {
        launch(UILaunch(premium: true))
        let menu = button("reader.speedMenu")
        menu.tap()
        assertExists(app.buttons["0.75x"], "the speed menu opens")
        choose(app.buttons["0.75x"])
        assertWait(menu, "value == %@", "0.75x", "the chosen speed shows on the menu")

        menu.tap()
        // Every speed is labelled with its real value — 1.25 is not "1.2x".
        assertExists(app.buttons["1.25x"])
        XCTAssertTrue(app.buttons["1.75x"].exists)
        assertExists(app.buttons["Turbo (1.25x)"])
        choose(app.buttons["Turbo (1.25x)"])
        assertWait(menu, "value == %@", "turbo", "Turbo replaces the speed")

        menu.tap()
        assertExists(app.buttons["2x"], "the speed menu opens again")
        choose(app.buttons["2x"])
        assertWait(menu, "value == %@", "2x", "a speed turns Turbo off")
    }
}
