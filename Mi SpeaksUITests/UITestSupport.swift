//
//  UITestSupport.swift
//  Mi SpeaksUITests
//
//  Launches Mi Speaks in its DEBUG-only `-UITestMode` (see the app's
//  UITestMode.swift): an isolated, seeded library, no iCloud / StoreKit /
//  CloudKit / Watch traffic, muted speech and no animations. Every test
//  starts from a known fixture, so assertions can name exact titles,
//  sentences and percentages.
//

import XCTest

/// The seeded libraries, mirroring `UITestMode.Fixture` in the app.
enum UIFixture: String {
    /// No speeches.
    case empty
    /// "Welcome to Mi Speaks" (6 sentences, 0%) and "Long Article" (40 sentences, 50%).
    case `default`
    /// The default two plus "Shopping Notes": the free library is full.
    case full
    /// The default two plus the 12-page demo book PDF with six chapters.
    case book
}

/// Fixed ids from `UITestMode`.
enum UIFixtureID {
    static let welcome = "11111111-0000-0000-0000-000000000001"
    static let article = "11111111-0000-0000-0000-000000000002"
    static let notes = "11111111-0000-0000-0000-000000000003"
    static let book = "BBBBBBBB-0000-0000-0000-000000000001"
}

struct UILaunch {
    var fixture: UIFixture = .default
    var premium = false
    var studio = false
    /// Forced banner state. Off unless a test is about the banner, so it never
    /// shifts the layout under other tests.
    var voiceBanner = false
    var voice: String?
    var openSpeech: String?
    var keepState = false

    var arguments: [String] {
        var args = ["-UITestMode", "-UITestFixture", fixture.rawValue,
                    "-UITestVoiceBanner", voiceBanner ? "1" : "0"]
        if premium { args.append("-UITestPremium") }
        if studio { args.append("-UITestStudio") }
        if let voice { args += ["-UITestVoice", voice] }
        if let openSpeech { args += ["-UITestOpenSpeech", openSpeech] }
        if keepState { args.append("-UITestKeepState") }
        // English chrome, so assertions on app-owned strings are stable.
        args += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        return args
    }
}

@MainActor
class MiSpeaksUITestCase: XCTestCase {

    var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() async throws {
        XCUIDevice.shared.orientation = .portrait
        app?.terminate()
        app = nil
    }

    var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// Launch with `options` and wait until the reader's chrome is up.
    @discardableResult
    func launch(_ options: UILaunch = UILaunch()) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = options.arguments
        app.launch()
        self.app = app
        XCTAssertTrue(
            app.buttons["reader.library"].waitForExistence(timeout: 30),
            "the reader never came up"
        )
        return app
    }

    // MARK: - Queries

    func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    func button(_ identifier: String) -> XCUIElement {
        app.buttons[identifier].firstMatch
    }

    func text(_ identifier: String) -> XCUIElement {
        app.staticTexts[identifier].firstMatch
    }

    /// The headline of the plans screen.
    var paywall: XCUIElement { app.descendants(matching: .any)["SuiteShowcaseHeadline"].firstMatch }

    /// A static text whose label contains `fragment`.
    func staticText(containing fragment: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", fragment)).firstMatch
    }

    /// Choose an item of an open menu. The menu is still growing when its items
    /// first exist, so on a slow machine the tap can land beside the item and
    /// leave the menu open. Choosing an item closes the menu; while it is still
    /// there after a tap, tap again. A choice that does nothing still fails in
    /// the assertion that follows.
    func choose(_ item: XCUIElement) {
        for _ in 0..<3 {
            item.tap()
            if item.waitForNonExistence(timeout: 3) { return }
        }
    }

    /// Turn a switch. In a list that is still loading, the row can move away
    /// under the tap; while the value hasn't changed, tap again. A switch that
    /// doesn't work still fails in the assertion that follows.
    func flip(_ knob: XCUIElement, of toggle: XCUIElement, to value: String) {
        for _ in 0..<3 {
            knob.tap()
            if wait(for: toggle, "value == %@", value, timeout: 3) { return }
        }
    }

    // MARK: - Waiting

    @discardableResult
    func wait(
        for element: XCUIElement, _ format: String, _ args: CVarArg...,
        timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line
    ) -> Bool {
        let predicate = NSPredicate(format: format, argumentArray: args)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        let result = XCTWaiter().wait(for: [expectation], timeout: timeout)
        return result == .completed
    }

    func assertWait(
        _ element: XCUIElement, _ format: String, _ args: CVarArg...,
        timeout: TimeInterval = 10, _ message: String = "",
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let predicate = NSPredicate(format: format, argumentArray: args)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        let result = XCTWaiter().wait(for: [expectation], timeout: timeout)
        if result != .completed { attachHierarchy() }
        XCTAssertEqual(
            result, .completed,
            "\(message) — \(format) \(args) not met; label=\(element.exists ? element.label : "<missing>") value=\(String(describing: element.exists ? element.value : nil))",
            file: file, line: line
        )
    }

    func assertExists(
        _ element: XCUIElement, timeout: TimeInterval = 10, _ message: String = "",
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let found = element.waitForExistence(timeout: timeout)
        if !found { attachHierarchy() }
        XCTAssertTrue(found, message, file: file, line: line)
    }

    func assertGone(
        _ element: XCUIElement, timeout: TimeInterval = 10, _ message: String = "",
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let gone = element.waitForNonExistence(timeout: timeout)
        if !gone { attachHierarchy() }
        XCTAssertTrue(gone, message, file: file, line: line)
    }

    /// The app's accessibility tree, attached when an assertion is about to
    /// fail, so a failure can be read without rerunning it.
    func attachHierarchy() {
        guard let app else { return }
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "hierarchy"
        tree.lifetime = .keepAlways
        add(tree)
    }

    // MARK: - Common flows

    /// The "Sentence N" caption under the reader's slider.
    var sentenceLabel: XCUIElement { text("reader.sentenceLabel") }
    var percentLabel: XCUIElement { text("reader.percent") }

    func sentenceNumber() -> Int {
        Int(sentenceLabel.label.replacingOccurrences(of: "Sentence ", with: "")) ?? -1
    }

    func percent() -> Int {
        Int(percentLabel.label.replacingOccurrences(of: "%", with: "")) ?? -1
    }

    /// The "Long Article" fixture's sentences read "This is sentence number N
    /// of the long article." — so the caption and the text on screen can be
    /// checked against each other. (Its first sentence, "Long Article.", is
    /// outside the reader's window once it is opened halfway through.)
    func assertArticleSentenceMatchesCaption(file: StaticString = #filePath, line: UInt = #line) {
        let number = sentenceNumber()
        XCTAssertGreaterThan(number, 1, sentenceLabel.label, file: file, line: line)
        XCTAssertTrue(
            app.staticTexts["This is sentence number \(number) of the long article."].waitForExistence(timeout: 5),
            "the article's sentence \(number) is on screen", file: file, line: line
        )
    }

    func openLibrary() {
        button("reader.library").tap()
        assertExists(app.navigationBars["Library"], "the library sheet opens")
    }

    /// Close a sheet: its Done button when it has one, a swipe down otherwise.
    func dismissSheet(doneButton: XCUIElement? = nil) {
        if let doneButton, doneButton.exists {
            doneButton.tap()
        } else {
            app.swipeDown(velocity: .fast)
        }
    }

    /// Dismiss the library sheet (no Done button) and wait for the reader.
    func closeLibrary() {
        let nav = app.navigationBars["Library"]
        if nav.exists {
            nav.swipeDown(velocity: .fast)
        }
        assertGone(nav, "the library closes")
    }

    func attachScreenshot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .deleteOnSuccess
        add(shot)
    }
}
