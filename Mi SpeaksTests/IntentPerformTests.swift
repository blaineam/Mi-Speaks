//
//  IntentPerformTests.swift
//  Mi SpeaksTests
//
//  The App Intents' perform() bodies — what Shortcuts and Siri actually run.
//  The premium gates are checked here, in the app, against the App Group
//  flag (never trusted from the caller), and the failure paths must throw the
//  right MiSpeaksIntentError before any audio is rendered or anything is
//  saved. Rendering itself is covered by TTSRendererTests with a mocked
//  synthesizer; nothing here synthesizes audio.
//

import AppIntents
import PDFKit
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Mi_Speaks

@MainActor
final class IntentPerformTests: XCTestCase {

    private var savedPremium: Any?
    private var createdSpeeches: [UUID] = []

    override func setUp() async throws {
        try await super.setUp()
        savedPremium = EntitlementManager.userDefaults.object(forKey: "hasPremium")
    }

    override func tearDown() async throws {
        for id in createdSpeeches { SpeechesManager.shared.remove(id: id) }
        createdSpeeches = []
        if let savedPremium {
            EntitlementManager.userDefaults.set(savedPremium, forKey: "hasPremium")
        } else {
            EntitlementManager.userDefaults.removeObject(forKey: "hasPremium")
        }
        try await super.tearDown()
    }

    private func setPremium(_ value: Bool) {
        EntitlementManager.userDefaults.set(value, forKey: "hasPremium")
    }

    private func savedSpeech(_ text: String) -> SpeechEntity {
        let speech = SpeechesManager.shared.add(speech: text)
        createdSpeeches.append(speech.id)
        return SpeechEntity.from(speech)
    }

    private let missingSpeech = SpeechEntity(id: UUID(), title: "Gone", progressPercentage: 0)

    /// Runs `body`, which must throw a MiSpeaksIntentError matching `matches`.
    private func assertIntentError(
        _ body: () async throws -> Void,
        file: StaticString = #filePath, line: UInt = #line,
        _ matches: (MiSpeaksIntentError) -> Bool
    ) async {
        do {
            try await body()
            XCTFail("expected a MiSpeaksIntentError", file: file, line: line)
        } catch let error as MiSpeaksIntentError {
            XCTAssertTrue(matches(error), "unexpected \(error)", file: file, line: line)
        } catch {
            XCTFail("unexpected error \(error)", file: file, line: line)
        }
    }

    private func isPremiumRequired(_ feature: String) -> (MiSpeaksIntentError) -> Bool {
        { error in
            if case .premiumRequired(let named) = error { return named == feature }
            return false
        }
    }

    private func isInvalidValue(_ error: MiSpeaksIntentError) -> Bool {
        if case .invalidValue = error { return true }
        return false
    }

    // MARK: RenderTTSIntent

    func testRenderRefusesWithoutPremium() async {
        setPremium(false)
        let intent = RenderTTSIntent()
        intent.text = "Read this aloud."
        intent.rate = 1.0
        await assertIntentError({ _ = try await intent.perform() },
                                isPremiumRequired(String(localized: "Audio export")))
    }

    func testRenderWithNothingToReadIsAnInvalidValue() async {
        setPremium(true)
        let intent = RenderTTSIntent()
        intent.text = "   \n "
        intent.rate = 1.0
        await assertIntentError({ _ = try await intent.perform() }, isInvalidValue)
    }

    func testRenderOfASpeechWhoseBodyIsGoneIsAnInvalidValue() async {
        setPremium(true)
        let intent = RenderTTSIntent()
        intent.speech = missingSpeech
        intent.rate = 1.0
        await assertIntentError({ _ = try await intent.perform() }, isInvalidValue)
    }

    func testRenderWithAVoiceThatIsNotInstalledRefusesBeforeRendering() async {
        setPremium(true)
        let intent = RenderTTSIntent()
        intent.text = "Hello."
        intent.voice = VoiceEntity(id: "com.example.not-a-voice", name: "Nobody", language: "en-US")
        intent.rate = 1.0
        await assertIntentError({ _ = try await intent.perform() }) { error in
            if case .voiceNotInstalled = error { return true }
            return false
        }
    }

    // MARK: ExportSpeechSectionIntent

    func testExportRefusesWithoutPremium() async {
        setPremium(false)
        let intent = ExportSpeechSectionIntent()
        intent.speech = savedSpeech("One. Two. Three.")
        intent.startSentence = 1
        intent.rate = 1.0
        await assertIntentError({ _ = try await intent.perform() },
                                isPremiumRequired(String(localized: "Audio export")))
    }

    func testExportOfAMissingSpeechIsSpeechNotFound() async {
        setPremium(true)
        let intent = ExportSpeechSectionIntent()
        intent.speech = missingSpeech
        intent.startSentence = 1
        intent.rate = 1.0
        await assertIntentError({ _ = try await intent.perform() }) { error in
            if case .speechNotFound = error { return true }
            return false
        }
    }

    func testExportOutOfRangeSentencesIsAnInvalidValue() async {
        setPremium(true)
        let intent = ExportSpeechSectionIntent()
        intent.speech = savedSpeech("One sentence here. And a second one.")
        intent.startSentence = 5
        intent.rate = 1.0
        await assertIntentError({ _ = try await intent.perform() }, isInvalidValue)

        intent.startSentence = 2
        intent.endSentence = 1
        await assertIntentError({ _ = try await intent.perform() }, isInvalidValue)
    }

    // MARK: ImportContentIntent

    func testImportRefusesWithoutPremiumAndSavesNothing() async {
        setPremium(false)
        let before = SpeechesManager.shared.speeches.count
        let intent = ImportContentIntent()
        intent.text = "Something worth keeping."
        await assertIntentError({ _ = try await intent.perform() },
                                isPremiumRequired(String(localized: "Saving speeches")))
        XCTAssertEqual(SpeechesManager.shared.speeches.count, before, "a refused import must not save")
    }

    func testImportWithNothingIsAnInvalidValue() async {
        setPremium(true)
        let before = SpeechesManager.shared.speeches.count
        let intent = ImportContentIntent()
        intent.text = "  "
        await assertIntentError({ _ = try await intent.perform() }, isInvalidValue)
        XCTAssertEqual(SpeechesManager.shared.speeches.count, before)
    }

    func testImportedTextBecomesASavedSpeech() async throws {
        setPremium(true)
        let body = "Imported from Shortcuts. It has two sentences."
        let before = Set(SpeechesManager.shared.speeches.map(\.id))

        let intent = ImportContentIntent()
        intent.text = "  \(body)\n"
        _ = try await intent.perform()

        let added = SpeechesManager.shared.speeches.filter { !before.contains($0.id) }
        XCTAssertEqual(added.count, 1)
        let speech = try XCTUnwrap(added.first)
        createdSpeeches.append(speech.id)
        XCTAssertEqual(SpeechEntity.from(speech).text(), body, "stored trimmed")
        XCTAssertEqual(speech.length, body.count)
    }

    // MARK: ImportContentIntent.extractText

    func testExtractTextReadsUTF8PlainText() async throws {
        let file = IntentFile(data: Data("Plain words.".utf8), filename: "note.txt", type: .plainText)
        let text = try await ImportContentIntent.extractText(from: file)
        XCTAssertEqual(text, "Plain words.")
    }

    func testExtractTextRefusesBytesThatAreNotText() async {
        let file = IntentFile(data: Data([0xFF, 0xFE, 0xFD, 0x00, 0xC3]), filename: "blob.txt", type: .plainText)
        await assertIntentError({ _ = try await ImportContentIntent.extractText(from: file) }, isInvalidValue)
    }

    func testExtractTextReadsAPDF() async throws {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 300))
        let data = renderer.pdfData { context in
            context.beginPage()
            ("The lighthouse keeper woke early." as NSString).draw(
                at: CGPoint(x: 20, y: 20), withAttributes: [.font: UIFont.systemFont(ofSize: 18)]
            )
            context.beginPage()
            ("Visibility good." as NSString).draw(
                at: CGPoint(x: 20, y: 20), withAttributes: [.font: UIFont.systemFont(ofSize: 18)]
            )
        }
        let file = IntentFile(data: data, filename: "book.pdf", type: .pdf)

        let text = try await ImportContentIntent.extractText(from: file)

        XCTAssertTrue(text.contains("The lighthouse keeper woke early."), text)
        XCTAssertTrue(text.contains("Visibility good."), "every page is read: \(text)")
    }

    func testExtractTextRefusesACorruptPDF() async {
        let file = IntentFile(data: Data("%PDF-1.4 truncated".utf8), filename: "bad.pdf", type: .pdf)
        await assertIntentError({ _ = try await ImportContentIntent.extractText(from: file) }, isInvalidValue)
    }

    func testExtractTextRefusesAnUnreadableImage() async {
        let file = IntentFile(data: Data("not an image".utf8), filename: "photo.png", type: .png)
        await assertIntentError({ _ = try await ImportContentIntent.extractText(from: file) }, isInvalidValue)
    }

    func testExtractTextRecognizesTextInAnImage() async throws {
        let size = CGSize(width: 900, height: 220)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            ("HELLO LIGHTHOUSE" as NSString).draw(
                at: CGPoint(x: 30, y: 60),
                withAttributes: [.font: UIFont.boldSystemFont(ofSize: 80), .foregroundColor: UIColor.black]
            )
        }
        let file = IntentFile(data: try XCTUnwrap(image.pngData()), filename: "sign.png", type: .png)

        let text = try await ImportContentIntent.extractText(from: file)

        XCTAssertTrue(text.uppercased().contains("LIGHTHOUSE"), "OCR read: \(text)")
    }

    // MARK: Playback intents

    func testPlayingAnUnknownSpeechIsSpeechNotFound() async {
        let intent = PlaySpeechIntent()
        intent.speech = missingSpeech
        await assertIntentError({ _ = try await intent.perform() }) { error in
            if case .speechNotFound = error { return true }
            return false
        }
    }

    func testPauseWhenNothingIsReadingIsNotSpeaking() async throws {
        try XCTSkipIf(SpeakEasy.shared.isSpeaking, "the shared engine is mid-read")
        await assertIntentError({ _ = try await PauseSpeechIntent().perform() }) { error in
            if case .notSpeaking = error { return true }
            return false
        }
    }

    func testResumeWhenNotPausedIsNotPaused() async throws {
        try XCTSkipIf(SpeakEasy.shared.isPaused, "the shared engine is paused")
        await assertIntentError({ _ = try await ResumeSpeechIntent().perform() }) { error in
            if case .notPaused = error { return true }
            return false
        }
    }

    func testSetVoiceRefusesAVoiceThatIsNotInstalled() async {
        let before = UserDefaults.standard.string(forKey: SpeakEasy.selectedVoiceDefaultsKey)
        let intent = SetVoiceIntent()
        intent.voice = VoiceEntity(id: "com.example.not-a-voice", name: "Nobody", language: "en-US")
        await assertIntentError({ _ = try await intent.perform() }) { error in
            if case .voiceNotInstalled = error { return true }
            return false
        }
        XCTAssertEqual(UserDefaults.standard.string(forKey: SpeakEasy.selectedVoiceDefaultsKey), before,
                       "a refused voice must not be selected")
    }

    func testSetSpeedValidatesTheRangeAndClearsTurbo() async throws {
        let engine = SpeakEasy.shared
        let (speed, turbo) = (engine.playbackSpeed, engine.turbo)
        defer { engine.playbackSpeed = speed; engine.turbo = turbo }

        let tooFast = SetSpeedIntent()
        tooFast.speed = 3.0
        await assertIntentError({ _ = try await tooFast.perform() }, isInvalidValue)
        XCTAssertEqual(engine.playbackSpeed, speed, "an out-of-range speed changes nothing")

        engine.turbo = true
        let intent = SetSpeedIntent()
        intent.speed = 1.5
        _ = try await intent.perform()
        XCTAssertEqual(engine.playbackSpeed, 1.5)
        XCTAssertFalse(engine.turbo, "an explicit speed replaces Turbo")
    }
}
