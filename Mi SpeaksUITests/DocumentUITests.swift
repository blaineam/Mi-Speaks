//
//  DocumentUITests.swift
//  Mi SpeaksUITests
//
//  PDF page view and chapters, the system pickers, export, deep links and
//  state restoration.
//

import XCTest

@MainActor
final class PDFBookUITests: MiSpeaksUITestCase {

    private func openBook() {
        launch(UILaunch(fixture: .book, openSpeech: UIFixtureID.book))
        assertExists(button("reader.pageViewToggle"), timeout: 15, "a PDF-backed speech offers page view")
    }

    func testPageViewShowsTheOriginalPagesAndTogglesBack() throws {
        openBook()
        XCTAssertFalse(button("reader.attachPDF").exists, "it already has its PDF")
        let toggle = button("reader.pageViewToggle")
        XCTAssertEqual(toggle.value as? String, "text")
        toggle.tap()
        assertExists(element("reader.pageView"), "the PDF pages replace the sentence list")
        XCTAssertEqual(toggle.value as? String, "pages")
        XCTAssertFalse(sentenceLabel.exists, "page view has no sentence caption")

        toggle.tap()
        assertGone(element("reader.pageView"))
        assertExists(sentenceLabel, "back to the text reader")
    }

    func testChaptersListTheDetectedHeadingsAndJump() throws {
        openBook()
        let chapters = button("reader.chapters")
        assertExists(chapters)
        chapters.tap()
        assertExists(app.navigationBars["Headings"], "detected headings are labelled as such")
        XCTAssertTrue(staticText(containing: "no table of contents").exists)
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'chapters.row.'"))
        XCTAssertEqual(rows.count, 6, "all six chapters are found")
        let first = button("chapters.row.0")
        XCTAssertTrue(first.label.contains("The Lantern Coast"), first.label)
        XCTAssertTrue(first.label.contains("p.1"), first.label)
        let third = button("chapters.row.2")
        XCTAssertTrue(third.label.contains("The Hardware Store"), third.label)

        let before = percent()
        third.tap()
        assertGone(app.navigationBars["Headings"], "choosing a chapter closes the list")
        assertWait(percentLabel, "label != %@", "\(before)%", "the reader jumps to the chapter")
        XCTAssertGreaterThan(percent(), before)
        assertExists(staticText(containing: "Marisol had run the hardware store"), "and shows its first sentence")
    }

    func testChaptersDoneClosesWithoutMoving() throws {
        openBook()
        button("reader.chapters").tap()
        assertExists(app.navigationBars["Headings"])
        button("chapters.done").tap()
        assertGone(app.navigationBars["Headings"])
        XCTAssertEqual(percentLabel.label, "0%")
    }

    func testLibraryRowShowsThePDFAndCanRemoveIt() throws {
        launch(UILaunch(fixture: .book))
        openLibrary()
        let book = button("library.row.\(UIFixtureID.book)")
        assertExists(book)
        assertWait(book, "label CONTAINS %@", "PDF", "the row says the PDF is kept")
        book.press(forDuration: 1.2)
        let remove = app.buttons["Remove PDF"]
        assertExists(remove)
        choose(remove)
        assertExists(staticText(containing: "Remove the PDF?"))
        app.buttons["Remove"].tap()
        assertWait(book, "NOT (label CONTAINS %@)", "PDF", "the PDF is gone; the text is kept")
        XCTAssertTrue(book.label.contains("The Lantern Coast") || book.label.contains("Chapter One"), book.label)
    }
}

@MainActor
final class PickerAndExportUITests: MiSpeaksUITestCase {

    func testImportPDFPresentsTheDocumentPickerAndCancels() throws {
        launch()
        button("reader.importPDF").tap()
        let cancel = app.buttons["Cancel"]
        assertExists(cancel, timeout: 15, "the document picker opens")
        cancel.tap()
        assertGone(cancel)
        assertExists(app.staticTexts["Welcome to Mi Speaks."], "nothing changed")
    }

    func testAttachPDFFromTheReaderPresentsThePicker() throws {
        launch()
        button("reader.attachPDF").tap()
        let cancel = app.buttons["Cancel"]
        assertExists(cancel, timeout: 15, "the document picker opens")
        cancel.tap()
        assertGone(cancel)
        XCTAssertTrue(button("reader.attachPDF").exists, "still no PDF attached")
    }

    func testScanTextPresentsThePhotoPickerAndCancels() throws {
        launch()
        button("reader.scanText").tap()
        let cancel = app.buttons["Cancel"]
        assertExists(cancel, timeout: 20, "the photo picker opens")
        cancel.tap()
        assertGone(cancel)
        assertExists(app.staticTexts["Welcome to Mi Speaks."], "nothing changed")
    }

    func testExportIsPremium() throws {
        launch()
        button("reader.export").tap()
        assertExists(staticText(containing: "Mi Speaks Premium"), timeout: 15, "export opens the paywall for free users")
    }

    /// Export renders the whole document to audio and hands it to the share
    /// sheet. The simulator's speech service renders no audio to a file, so
    /// there the export must end in its explained error instead — either
    /// way it finishes, says what happened, and can be started again.
    func testExportFinishesWithTheShareSheetOrAnExplainedError() throws {
        launch(UILaunch(premium: true))
        assertExists(app.staticTexts["Welcome to Mi Speaks."])
        button("reader.export").tap()
        let outcome = app.descendants(matching: .any).matching(NSPredicate(
            format: "elementType == %d OR identifier == %@",
            XCUIElement.ElementType.alert.rawValue, "ActivityListView"
        )).firstMatch
        assertExists(outcome, timeout: 60, "export ends in the share sheet or an explained error")
        let alert = app.alerts.firstMatch
        if alert.exists {
            XCTAssertFalse(alert.label.isEmpty, "the failure says why")
            alert.buttons["OK"].tap()
            assertGone(alert)
        } else {
            let close = app.buttons["Close"]
            if close.waitForExistence(timeout: 5) {
                close.tap()
            } else if isPad {
                // An iPad share sheet is a popover: a tap outside it closes it.
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.05)).tap()
            } else {
                app.swipeDown(velocity: .fast)
            }
            assertGone(element("ActivityListView"))
        }
        assertExists(button("reader.export"), "export can be started again")
        XCTAssertFalse(element("reader.exportProgress").exists, "nothing is left exporting")
        XCTAssertTrue(button("reader.playPause").isHittable)
    }
}

@MainActor
final class DeepLinkUITests: MiSpeaksUITestCase {

    func testSpeechLinkOpensThatSpeech() throws {
        launch()
        assertExists(app.staticTexts["Welcome to Mi Speaks."])
        app.open(URL(string: "mispeaks://speech/\(UIFixtureID.article)")!)
        assertWait(percentLabel, "label == %@", "50%", timeout: 15, "the link opens the article where it was left")
        assertArticleSentenceMatchesCaption()
        XCTAssertEqual(button("reader.playPause").value as? String, "stopped", "without ?play=1 it waits")
    }

    func testSpeechLinkWithPlayStartsReading() throws {
        launch()
        app.open(URL(string: "mispeaks://speech/\(UIFixtureID.article)?play=1")!)
        assertWait(button("reader.playPause"), "value == %@", "playing", timeout: 20, "?play=1 starts reading")
        button("reader.playPause").tap()
        assertWait(button("reader.playPause"), "value == %@", "stopped")
    }

    func testUnknownSpeechLinkLeavesTheReaderAlone() throws {
        launch()
        assertExists(app.staticTexts["Welcome to Mi Speaks."])
        app.open(URL(string: "mispeaks://speech/22222222-0000-0000-0000-000000000009")!)
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        XCTAssertTrue(app.staticTexts["Welcome to Mi Speaks."].waitForExistence(timeout: 5),
                      "the current speech stays")
        XCTAssertEqual(sentenceLabel.label, "Sentence 1")
    }
}

@MainActor
final class StateRestorationUITests: MiSpeaksUITestCase {

    func testBackgroundingKeepsTheSpeechAndPosition() throws {
        launch(UILaunch(openSpeech: UIFixtureID.article))
        assertWait(percentLabel, "label == %@", "50%")
        let sentence = sentenceLabel.label
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        assertWait(percentLabel, "label == %@", "50%")
        assertArticleSentenceMatchesCaption()
        XCTAssertEqual(sentenceLabel.label, sentence)
    }

    func testRelaunchRestoresTheLastSpeech() throws {
        launch()
        openLibrary()
        button("library.row.\(UIFixtureID.article)").tap()
        assertWait(percentLabel, "label == %@", "50%")
        assertArticleSentenceMatchesCaption()
        // Scene state is written when the scene leaves the foreground.
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
        app.terminate()

        launch(UILaunch(keepState: true))
        assertWait(percentLabel, "label == %@", "50%", timeout: 15, "the last speech comes back, not the first")
        assertArticleSentenceMatchesCaption()
    }
}
