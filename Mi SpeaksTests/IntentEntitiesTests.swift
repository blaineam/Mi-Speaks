//
//  IntentEntitiesTests.swift
//  Mi SpeaksTests
//
//  Entity mapping, sentence-section slicing, the settings allowlist, and
//  deep-link routing. Voice entity tests use the simulator's installed
//  voices (a local, offline API).
//

import AVFoundation
import XCTest
@testable import Mi_Speaks

@MainActor
final class IntentEntitiesTests: XCTestCase {

    // MARK: - SpeechEntity

    func testSpeechEntityFromSpeechMapsFields() {
        let speech = Speech(id: UUID(), length: 100, playbackPosition: 50)
        ADadta.shared.store("A test speech body. With two sentences.", forKey: "Mi-Speaks-Speech-" + speech.id.uuidString)
        defer { ADadta.shared.remove("Mi-Speaks-Speech-" + speech.id.uuidString) }

        let entity = SpeechEntity.from(speech)
        XCTAssertEqual(entity.id, speech.id)
        XCTAssertEqual(entity.title, "A test speech body. With two sentences.")
        XCTAssertEqual(entity.progressPercentage, 50)
        XCTAssertEqual(entity.text(), "A test speech body. With two sentences.")
    }

    func testSpeechEntityMissingTextFallsBack() {
        let speech = Speech(id: UUID(), length: 0, playbackPosition: 0)
        let entity = SpeechEntity.from(speech)
        XCTAssertEqual(entity.title, "Empty Speech")
        XCTAssertNil(entity.text())
    }

    func testSpeechEntityAttributeSetForSpotlight() {
        let entity = SpeechEntity(id: UUID(), title: "My Title", progressPercentage: 30)
        XCTAssertEqual(entity.attributeSet.title, "My Title")
        XCTAssertEqual(entity.attributeSet.contentDescription, "30% read")
    }

    // MARK: - VoiceEntity (dynamic over installed voices)

    func testAllInstalledReflectsSystemVoices() {
        let entities = VoiceEntity.allInstalled()
        let systemCount = AVSpeechSynthesisVoice.speechVoices().count
        XCTAssertEqual(entities.count, systemCount)
        // Sorted by name (same localized comparator the entity uses)
        let names = entities.map { $0.name }
        let sorted = names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        XCTAssertEqual(names, sorted)
    }

    func testVoiceLookupByNameIsCaseInsensitive() async throws {
        guard let sample = AVSpeechSynthesisVoice.speechVoices().first else {
            throw XCTSkip("No voices installed on this simulator")
        }
        let query = VoiceEntityQuery()
        let matches = try await query.entities(matching: sample.name.uppercased())
        XCTAssertTrue(matches.contains { $0.id == sample.identifier })
    }

    func testVoiceEntityResolvesBackToAVVoice() throws {
        guard let sample = AVSpeechSynthesisVoice.speechVoices().first else {
            throw XCTSkip("No voices installed on this simulator")
        }
        let entity = VoiceEntity.from(sample)
        XCTAssertEqual(entity.avVoice()?.identifier, sample.identifier)
    }

    func testVoiceQueryByIdentifier() async throws {
        guard let sample = AVSpeechSynthesisVoice.speechVoices().first else {
            throw XCTSkip("No voices installed on this simulator")
        }
        let query = VoiceEntityQuery()
        let found = try await query.entities(for: [sample.identifier])
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].name, sample.name)
    }

    // MARK: - ExportSpeechSection slicing

    func testSectionTextSelectsSentenceRange() throws {
        let text = "One fish. Two fish! Red fish? Blue fish."
        XCTAssertEqual(try RenderSupport.sectionText(of: text, startSentence: 2, endSentence: 3), "Two fish! Red fish?")
        XCTAssertEqual(try RenderSupport.sectionText(of: text, startSentence: 1, endSentence: 1), "One fish.")
        XCTAssertEqual(try RenderSupport.sectionText(of: text, startSentence: 4, endSentence: nil), "Blue fish.")
    }

    func testSectionTextNilEndRunsToEnd() throws {
        let text = "One fish. Two fish! Red fish?"
        XCTAssertEqual(try RenderSupport.sectionText(of: text, startSentence: 2, endSentence: nil), "Two fish! Red fish?")
    }

    func testSectionTextRejectsOutOfBounds() {
        let text = "One fish. Two fish!"
        XCTAssertThrowsError(try RenderSupport.sectionText(of: text, startSentence: 0, endSentence: nil))
        XCTAssertThrowsError(try RenderSupport.sectionText(of: text, startSentence: 3, endSentence: nil))
        XCTAssertThrowsError(try RenderSupport.sectionText(of: text, startSentence: 1, endSentence: 5))
        XCTAssertThrowsError(try RenderSupport.sectionText(of: text, startSentence: 2, endSentence: 1))
    }

    func testSectionIndicesMatchReaderParsing() {
        // The reader and the intent must agree on what "sentence N" means.
        let text = "Dr. Smith arrived. It was 3.5 hours late! Why?"
        let sentences = SentenceParser.parse(text)
        XCTAssertEqual(try? RenderSupport.sectionText(of: text, startSentence: 1, endSentence: 1), sentences[0].text)
        XCTAssertEqual(try? RenderSupport.sectionText(of: text, startSentence: sentences.count, endSentence: nil), sentences.last?.text)
    }

    // MARK: - Settings catalog allowlist

    @MainActor
    func testPremiumStatusIsGettableButNeverSettable() {
        XCTAssertEqual(SettingsCatalog.entries[.premiumStatus]?.isGettable, true)
        XCTAssertEqual(SettingsCatalog.entries[.premiumStatus]?.isSettable, false)
        XCTAssertThrowsError(try SettingsCatalog.apply("active", to: .premiumStatus))
    }

    @MainActor
    func testEveryEnumCaseHasACatalogEntry() {
        for setting in MiSpeaksSetting.allCases {
            XCTAssertNotNil(SettingsCatalog.entries[setting], "\(setting) missing from allowlist catalog")
        }
    }

    @MainActor
    func testSetPlaybackSpeedValidatesRange() {
        XCTAssertThrowsError(try SettingsCatalog.apply("9", to: .playbackSpeed))
        XCTAssertThrowsError(try SettingsCatalog.apply("abc", to: .playbackSpeed))
        XCTAssertNoThrow(try SettingsCatalog.apply("1.5", to: .playbackSpeed))
        XCTAssertEqual(SpeakEasy.shared.playbackSpeed, 1.5)
        // restore
        try? SettingsCatalog.apply("1", to: .playbackSpeed)
    }

    /// Two significant digits ("%.2g") reported 1.25 as "1.2" and 1.75 as
    /// "1.8" — here, in the Set Speed dialog and on the reader's speed menu.
    @MainActor
    func testPlaybackSpeedIsReportedExactly() throws {
        defer { try? SettingsCatalog.apply("1", to: .playbackSpeed) }
        for (input, expected) in [("1.25", "1.25"), ("1.75", "1.75"), ("0.75", "0.75"), ("2", "2"), ("0.5", "0.5")] {
            try SettingsCatalog.apply(input, to: .playbackSpeed)
            XCTAssertEqual(try SettingsCatalog.currentValue(of: .playbackSpeed), expected)
        }
    }

    @MainActor
    func testTurboModeParsesBooleans() throws {
        try SettingsCatalog.apply("on", to: .turboMode)
        XCTAssertTrue(SpeakEasy.shared.turbo)
        XCTAssertEqual(try SettingsCatalog.currentValue(of: .turboMode), "on")
        try SettingsCatalog.apply("off", to: .turboMode)
        XCTAssertFalse(SpeakEasy.shared.turbo)
        XCTAssertThrowsError(try SettingsCatalog.apply("sideways", to: .turboMode))
    }

    @MainActor
    func testSetSelectedVoiceRequiresInstalledVoice() throws {
        XCTAssertThrowsError(try SettingsCatalog.apply("Definitely Not A Voice 9000", to: .selectedVoice))
        guard let sample = AVSpeechSynthesisVoice.speechVoices().first else {
            throw XCTSkip("No voices installed on this simulator")
        }
        let previous = UserDefaults.standard.string(forKey: SpeakEasy.selectedVoiceDefaultsKey)
        defer { UserDefaults.standard.set(previous, forKey: SpeakEasy.selectedVoiceDefaultsKey) }
        try SettingsCatalog.apply(sample.name, to: .selectedVoice)
        XCTAssertEqual(try SettingsCatalog.currentValue(of: .selectedVoice), sample.name)
    }

    // MARK: - Deep link routing

    func testDeepLinkURLRoundTrip() {
        let id = UUID()
        let url = AppRouter.deepLinkURL(for: id, autoplay: true)
        XCTAssertEqual(url.scheme, "mispeaks")
        let router = AppRouter()
        XCTAssertEqual(router.handle(url: url), id)
    }

    func testDeepLinkRejectsForeignURLs() {
        let router = AppRouter()
        XCTAssertNil(router.handle(url: URL(string: "https://example.com/speech/123")!))
        XCTAssertNil(router.handle(url: URL(string: "mispeaks://speech/not-a-uuid")!))
        XCTAssertNil(router.handle(url: URL(string: "mispeaks://other/\(UUID().uuidString)")!))
    }

    func testSpotlightIdentifierRouting() {
        let id = UUID()
        let router = AppRouter()
        XCTAssertEqual(router.handleSpotlight(identifier: id.uuidString), id)
        XCTAssertNil(router.handleSpotlight(identifier: "garbage"))
    }

    func testRoutedSpeechIsPublishedOnMain() {
        let id = UUID()
        let router = AppRouter()
        router.route(to: id, autoplay: true)
        let expectation = expectation(description: "published")
        DispatchQueue.main.async {
            XCTAssertEqual(router.pendingSpeechID, id)
            XCTAssertTrue(router.pendingAutoplay)
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)
    }
}
