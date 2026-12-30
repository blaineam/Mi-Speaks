//
//  LibraryUITests.swift
//  Mi SpeaksUITests
//
//  The library sheet: rows, opening a speech, creating and deleting, the free
//  tier's limit, and the per-document context menu.
//

import XCTest

@MainActor
final class LibraryUITests: MiSpeaksUITestCase {

    private func row(_ id: String) -> XCUIElement { button("library.row.\(id)") }

    /// The free-tier footer, a button whose label leads with the slot count.
    private var freeSlots: XCUIElement { button("library.freeSlotsButton") }

    func testLibraryListsSpeechesWithProgressAndFreeSlots() throws {
        launch()
        openLibrary()
        let welcome = row(UIFixtureID.welcome)
        let article = row(UIFixtureID.article)
        assertExists(welcome)
        XCTAssertTrue(welcome.label.contains("Welcome to Mi Speaks"), welcome.label)
        XCTAssertTrue(welcome.label.contains("0%"), welcome.label)
        XCTAssertTrue(article.label.contains("Long Article"), article.label)
        XCTAssertTrue(article.label.contains("50%"), article.label)
        assertWait(freeSlots, "label BEGINSWITH %@", "1 of 3 free saves left")
        // The welcome speech has prepared Studio audio in the fixture.
        assertWait(welcome, "label CONTAINS %@", "Heart", "the row says it is prepared, and in which voice")
        XCTAssertTrue(button("library.storage").exists)
    }

    func testOpeningASpeechShowsItInTheReaderWhereItWasLeft() throws {
        launch()
        openLibrary()
        row(UIFixtureID.article).tap()
        assertGone(app.navigationBars["Library"], "choosing a speech closes the library")
        assertWait(percentLabel, "label == %@", "50%", "the article opens at its saved position")
        assertArticleSentenceMatchesCaption()
        XCTAssertTrue((19...22).contains(sentenceNumber()), sentenceLabel.label)
        XCTAssertEqual(button("reader.editToggle").value as? String, "reading")
    }

    func testNewSpeechStartsAnEmptyDocumentInTheEditor() throws {
        launch(UILaunch(fixture: .empty))
        XCTAssertTrue(app.textViews["SpeechEditor"].waitForExistence(timeout: 5),
                      "with nothing saved the app opens on the editor")
        openLibrary()
        assertWait(freeSlots, "label BEGINSWITH %@", "3 of 3 free saves left")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library.row.'")).count, 0)

        button("library.new").tap()
        assertGone(app.navigationBars["Library"])
        let editor = app.textViews["SpeechEditor"]
        assertExists(editor, "a new speech opens in the editor")
        XCTAssertTrue(((editor.value as? String) ?? "").isEmpty)

        openLibrary()
        assertWait(freeSlots, "label BEGINSWITH %@", "2 of 3 free saves left", "the new speech uses a slot")
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library.row.'"))
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows.firstMatch.label.contains("Empty Speech"), rows.firstMatch.label)
    }

    func testSwipeToDeleteRemovesTheSpeechAndFreesASlot() throws {
        launch()
        openLibrary()
        let article = row(UIFixtureID.article)
        assertExists(article)
        article.swipeLeft()
        let delete = app.buttons["Delete"]
        assertExists(delete, "swiping reveals Delete")
        delete.tap()
        assertGone(article, "the row is removed")
        assertWait(freeSlots, "label BEGINSWITH %@", "2 of 3 free saves left")
        XCTAssertTrue(row(UIFixtureID.welcome).exists, "the other speech is untouched")
    }

    func testAFullFreeLibraryOffersPremiumInsteadOfANewSpeech() throws {
        launch(UILaunch(fixture: .full))
        openLibrary()
        assertWait(freeSlots, "label BEGINSWITH %@", "Your free library is full")
        button("library.new").tap()
        assertExists(staticText(containing: "Mi Speaks Premium"), timeout: 15,
                     "the paywall opens instead of a fourth speech")
        dismissSheet()
        assertExists(app.navigationBars["Library"], "back in the library")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library.row.'")).count, 3,
                       "nothing was added")
    }

    func testPremiumLibraryHasNoFreeTierFooter() throws {
        launch(UILaunch(fixture: .full, premium: true))
        openLibrary()
        assertExists(row(UIFixtureID.notes))
        XCTAssertFalse(freeSlots.exists, "Premium is unlimited")
        button("library.new").tap()
        assertGone(app.navigationBars["Library"], "a fourth speech is simply created")
        assertExists(app.textViews["SpeechEditor"])
    }

    func testFreeSlotFooterOpensThePaywall() throws {
        launch()
        openLibrary()
        freeSlots.tap()
        assertExists(staticText(containing: "Mi Speaks Premium"), timeout: 15)
    }

    func testContextMenuRemovesPreparedAudio() throws {
        launch()
        openLibrary()
        let welcome = row(UIFixtureID.welcome)
        assertWait(welcome, "label CONTAINS %@", "Heart")
        welcome.press(forDuration: 1.2)
        let remove = app.buttons["Remove Prepared Audio"]
        assertExists(remove, "the menu manages prepared audio")
        XCTAssertTrue(app.buttons["Attach PDF…"].exists, "and the PDF")
        choose(remove)
        let confirm = app.buttons["Remove"]
        assertExists(confirm, "removing asks first")
        XCTAssertTrue(staticText(containing: "of prepared audio?").exists)
        confirm.tap()
        assertWait(welcome, "NOT (label CONTAINS %@)", "Heart", "the row no longer says it is prepared")
    }

    func testContextMenuCanAttachAPDF() throws {
        launch()
        openLibrary()
        let article = row(UIFixtureID.article)
        assertExists(article)
        article.press(forDuration: 1.2)
        let attach = app.buttons["Attach PDF…"]
        assertExists(attach)
        XCTAssertTrue(app.staticTexts["Not prepared"].exists || app.buttons["Not prepared"].exists,
                      "the menu says what is kept for this document")
        choose(attach)
        // The system document picker: present, then cancel.
        let cancel = app.buttons["Cancel"]
        assertExists(cancel, timeout: 15, "the document picker opens")
        cancel.tap()
        assertGone(cancel)
        assertExists(app.navigationBars["Library"], "back in the library")
    }
}
