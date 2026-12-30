//
//  SheetsUITests.swift
//  Mi SpeaksUITests
//
//  Storage, Help, the Studio Voice lab, the voice picker and the
//  better-voices guide.
//

import XCTest

@MainActor
final class StorageUITests: MiSpeaksUITestCase {

    func testStorageFromTheLibraryShowsWhatIsKeptAndClearsIt() throws {
        launch()
        openLibrary()
        button("library.storage").tap()
        assertExists(app.navigationBars["Storage"])
        XCTAssertEqual(text("storage.model.detail").label, "Not installed.")
        XCTAssertEqual(text("storage.pdfs.size").label, "Zero KB", "no PDFs in this fixture")
        XCTAssertFalse(button("storage.pdfs.clear").exists, "nothing to clear")

        let audio = text("storage.audio.size")
        XCTAssertNotEqual(audio.label, "Zero KB", "the fixture's prepared audio is counted")
        button("storage.audio.clear").tap()
        assertWait(audio, "label == %@", "Zero KB", "Clear removes the prepared audio")
        assertGone(button("storage.audio.clear"))
    }

    func testStorageCountsAndClearsImportedPDFs() throws {
        launch(UILaunch(fixture: .book))
        openLibrary()
        button("library.storage").tap()
        let pdfs = text("storage.pdfs.size")
        assertExists(pdfs)
        XCTAssertNotEqual(pdfs.label, "Zero KB", "the book's PDF is counted")
        button("storage.pdfs.clear").tap()
        assertWait(pdfs, "label == %@", "Zero KB")
        XCTAssertTrue(app.staticTexts["None."].exists)
    }

    func testStorageWithTheStudioModelInstalledOffersRemoval() throws {
        launch(UILaunch(premium: true, studio: true))
        openLibrary()
        button("library.storage").tap()
        let detail = text("storage.model.detail")
        assertExists(detail)
        XCTAssertEqual(detail.label, "The neural voices and their 28 voice packs.")
        button("storage.model.clear").tap()
        assertExists(app.alerts["Remove the voice model?"], "removal asks first")
        app.alerts.buttons["Keep"].tap()
        assertGone(app.alerts["Remove the voice model?"])
        XCTAssertEqual(detail.label, "The neural voices and their 28 voice packs.", "Keep keeps it")
    }
}

@MainActor
final class HelpUITests: MiSpeaksUITestCase {

    private func scrollHelp(to target: XCUIElement) {
        let scroll = element("help.scroll")
        // The sheet can still be presenting when the Help tap returns on a
        // loaded machine; swiping before it exists fails the query outright.
        assertExists(scroll, timeout: 15, "the Help sheet is up")
        var swipes = 0
        while !target.isHittable && swipes < 20 {
            scroll.swipeUp(velocity: .fast)
            swipes += 1
        }
    }

    func testHelpShowsTipsButtonGuideAndSupport() throws {
        launch()
        button("reader.help").tap()
        assertExists(app.staticTexts["Helpful Tips"], "Help opens")
        XCTAssertTrue(app.staticTexts["Voices"].exists)
        let guide = app.staticTexts["Button Guide"]
        scrollHelp(to: guide)
        XCTAssertTrue(guide.isHittable, "the button guide is further down")
        let support = app.staticTexts["Feedback & Support"]
        scrollHelp(to: support)
        XCTAssertTrue(support.isHittable, "support is at the end")
        XCTAssertTrue(app.staticTexts["Enjoying Mi Speaks?"].exists)
    }

    func testHelpOpensStorage() throws {
        launch()
        button("reader.help").tap()
        let storage = button("help.storage")
        scrollHelp(to: storage)
        storage.tap()
        assertExists(app.navigationBars["Storage"], "Storage opens from Help")
        assertExists(text("storage.model.detail"))
    }

    func testHelpOpensTheStudioVoiceLab() throws {
        launch()
        button("reader.help").tap()
        let lab = button("help.studioLab")
        scrollHelp(to: lab)
        lab.tap()
        assertExists(app.navigationBars["Studio Voices"], "the developer lab opens")
        assertExists(text("lab.simulatorNote"), "the simulator explains its stand-in voice")
        assertExists(button("lab.install"), "and offers the download — never tapped here")
    }

    func testStudioVoiceLabWithTheModelInstalledShowsTheReader() throws {
        launch(UILaunch(premium: true, studio: true))
        button("reader.help").tap()
        let lab = button("help.studioLab")
        scrollHelp(to: lab)
        lab.tap()
        assertExists(staticText(containing: "Model installed"))
        let play = button("lab.playStop")
        assertExists(play)
        XCTAssertEqual(play.label, "Play")
        play.tap()
        assertWait(play, "label == %@", "Stop", timeout: 20, "the lab starts reading")
        play.tap()
        assertWait(play, "label == %@", "Play", "and stops")
    }
}

@MainActor
final class VoicePickerUITests: MiSpeaksUITestCase {

    private var voiceRows: XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'voicePicker.voice.'"))
    }

    func testSelectingAVoiceMarksItAndCloses() throws {
        launch()
        button("reader.voicePicker").tap()
        assertExists(app.navigationBars["Select Voice"])
        let first = voiceRows.firstMatch
        assertExists(first, timeout: 20, "system voices load")
        let pick = voiceRows.count > 1 ? voiceRows.element(boundBy: 1) : first
        let identifier = pick.identifier
        pick.tap()
        assertGone(app.navigationBars["Select Voice"], "choosing a voice closes the picker")

        button("reader.voicePicker").tap()
        let again = app.buttons[identifier]
        assertExists(again, timeout: 20)
        XCTAssertEqual(again.value as? String, "selected", "the chosen voice keeps its checkmark")
        button("voicePicker.done").tap()
        assertGone(app.navigationBars["Select Voice"])
    }

    func testShowAllLanguagesWidensTheList() throws {
        launch()
        button("reader.voicePicker").tap()
        assertExists(voiceRows.firstMatch, timeout: 20)
        let footer = staticText(containing: "Showing voices for your language")
        XCTAssertTrue(footer.exists)
        // A language code ("en-US") on a row is the caption All Languages adds.
        let languageCaption = NSPredicate(format: "label MATCHES %@", ".*[a-z]{2,3}-[A-Z]{2}.*")
        XCTAssertFalse(languageCaption.evaluate(with: voiceRows.firstMatch), voiceRows.firstMatch.label)
        let toggle = app.switches["voicePicker.showAllLanguages"]
        // The row's own switch: a tap on the row centre lands on its label,
        // which does not flip a List toggle on iOS 27.
        let knob = toggle.switches.firstMatch
        flip(knob, of: toggle, to: "1")
        assertGone(footer, "the locale note goes")
        assertWait(toggle, "value == '1'")
        // The list is lazy, so its row count says nothing; the captions do.
        assertWait(voiceRows.firstMatch, "label MATCHES %@", ".*[a-z]{2,3}-[A-Z]{2}.*", "every row names its language")
        flip(knob, of: toggle, to: "0")
        assertExists(footer)
    }

    func testGetBetterVoicesPushesTheGuide() throws {
        launch()
        button("reader.voicePicker").tap()
        let better = button("voicePicker.betterVoices")
        assertExists(better)
        better.tap()
        assertExists(app.navigationBars["Better Voices"])
        assertExists(staticText(containing: "Mi Speaks can sound a lot better"))
        app.navigationBars["Better Voices"].buttons.firstMatch.tap()
        assertExists(app.navigationBars["Select Voice"], "back to the picker")
    }

    func testStudioVoicesArePremium() throws {
        launch(UILaunch(studio: true))
        button("reader.voicePicker").tap()
        assertExists(app.staticTexts["Studio Voices are part of Premium."])
    }

    func testPremiumListsStudioVoicesAndSelectsOne() throws {
        launch(UILaunch(premium: true, studio: true))
        button("reader.voicePicker").tap()
        let heart = button("voicePicker.studio.af_heart")
        assertExists(heart, timeout: 15, "the Studio section lists its voices")
        XCTAssertFalse(button("voicePicker.betterVoices").exists, "no downgrade offer once Studio is here")
        button("voicePicker.studio.af_bella").tap()
        assertGone(app.navigationBars["Select Voice"])
        // A Studio voice offers to prepare the whole document.
        assertExists(button("reader.prepare"), timeout: 10)
    }
}

@MainActor
final class VoiceGuideUITests: MiSpeaksUITestCase {

    func testBannerOpensTheGuide() throws {
        launch(UILaunch(voiceBanner: true))
        let banner = button("reader.voiceBanner")
        assertExists(banner, "a device with only Compact voices is nudged")
        XCTAssertTrue(button("reader.playPause").isHittable, "inline, not modal")
        banner.tap()
        assertExists(app.navigationBars["Better Voices"])
        button("voiceGuide.done").tap()
        assertGone(app.navigationBars["Better Voices"])
        XCTAssertTrue(button("reader.playPause").isHittable, "the app is interactive again")
        XCTAssertTrue(banner.exists, "opening the guide does not dismiss the nudge")
    }

    func testDismissedBannerStaysDismissedAcrossLaunches() throws {
        launch(UILaunch(voiceBanner: true))
        let banner = button("reader.voiceBanner")
        assertExists(banner)
        button("reader.voiceBanner.dismiss").tap()
        assertGone(banner, "the banner can be closed")

        // Background first so the dismissal is flushed to disk before the kill.
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
        app.terminate()
        launch(UILaunch(voiceBanner: true, keepState: true))
        XCTAssertFalse(button("reader.voiceBanner").waitForExistence(timeout: 3),
                       "and stays closed on the next launch")
    }

    func testNoBannerWhenBetterVoicesAreInstalled() throws {
        launch(UILaunch(voiceBanner: false))
        XCTAssertFalse(button("reader.voiceBanner").waitForExistence(timeout: 3))
    }
}
