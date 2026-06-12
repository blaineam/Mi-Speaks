//
//  VoiceCatalogTests.swift
//  Mi SpeaksTests
//
//  Voice-list policy: locale filtering, "Show All Languages", and Personal
//  Voice gating — all on stubs, independent of which voices the test host
//  has installed.
//

import XCTest
@testable import Mi_Speaks

private struct StubVoice: VoiceDescribing, Equatable {
    let voiceName: String
    let voiceLanguage: String
    var isPersonal: Bool = false
}

final class VoiceCatalogTests: XCTestCase {

    private let voices: [StubVoice] = [
        StubVoice(voiceName: "Samantha", voiceLanguage: "en-US"),
        StubVoice(voiceName: "Daniel", voiceLanguage: "en-GB"),
        StubVoice(voiceName: "Karen", voiceLanguage: "en-AU"),
        StubVoice(voiceName: "Amélie", voiceLanguage: "fr-CA"),
        StubVoice(voiceName: "Anna", voiceLanguage: "de-DE"),
        StubVoice(voiceName: "Blaine", voiceLanguage: "en-US", isPersonal: true),
    ]

    // MARK: - Language prefix

    func testLanguagePrefixVariants() {
        XCTAssertEqual(VoiceCatalog.languagePrefix(for: "en-US"), "en")
        XCTAssertEqual(VoiceCatalog.languagePrefix(for: "en_US"), "en")
        XCTAssertEqual(VoiceCatalog.languagePrefix(for: "fr"), "fr")
        XCTAssertEqual(VoiceCatalog.languagePrefix(for: "PT-BR"), "pt")
        XCTAssertEqual(VoiceCatalog.languagePrefix(for: ""), "en", "empty input falls back to en")
    }

    // MARK: - Locale filtering

    func testLocaleFilterKeepsAllRegionalVariantsOfUserLanguage() {
        let result = VoiceCatalog.displayVoices(
            from: voices, localeIdentifier: "en-US",
            showAllLanguages: false, personalVoicesAllowed: true
        )
        XCTAssertEqual(
            result.map(\.voiceName),
            ["Blaine", "Daniel", "Karen", "Samantha"],
            "en-* voices only (US, GB, AU), name-sorted; no French or German"
        )
    }

    func testLocaleFilterForOtherLanguage() {
        let result = VoiceCatalog.displayVoices(
            from: voices, localeIdentifier: "fr-FR",
            showAllLanguages: false, personalVoicesAllowed: true
        )
        XCTAssertEqual(result.map(\.voiceName), ["Amélie"])
    }

    func testShowAllLanguagesKeepsEverythingLocalFirst() {
        let result = VoiceCatalog.displayVoices(
            from: voices, localeIdentifier: "de-DE",
            showAllLanguages: true, personalVoicesAllowed: true
        )
        XCTAssertEqual(result.count, voices.count)
        XCTAssertEqual(result.first?.voiceName, "Anna", "user's language sorts first")
        XCTAssertEqual(
            Array(result.dropFirst()).map(\.voiceName),
            ["Amélie", "Blaine", "Daniel", "Karen", "Samantha"],
            "remaining voices name-sorted"
        )
    }

    // MARK: - Personal Voice gating

    func testPersonalVoicesExcludedWithoutAuthorization() {
        let filtered = VoiceCatalog.displayVoices(
            from: voices, localeIdentifier: "en-US",
            showAllLanguages: false, personalVoicesAllowed: false
        )
        XCTAssertFalse(filtered.contains { $0.isPersonal },
                       "a voice that can't speak must never be listed")
        XCTAssertEqual(filtered.map(\.voiceName), ["Daniel", "Karen", "Samantha"])
    }

    func testPersonalVoicesExcludedEvenWhenShowingAllLanguages() {
        let filtered = VoiceCatalog.displayVoices(
            from: voices, localeIdentifier: "en-US",
            showAllLanguages: true, personalVoicesAllowed: false
        )
        XCTAssertFalse(filtered.contains { $0.isPersonal })
        XCTAssertEqual(filtered.count, voices.count - 1)
    }

    func testPersonalVoicesIncludedWhenAuthorized() {
        let filtered = VoiceCatalog.displayVoices(
            from: voices, localeIdentifier: "en-US",
            showAllLanguages: false, personalVoicesAllowed: true
        )
        XCTAssertTrue(filtered.contains { $0.voiceName == "Blaine" })
    }

    func testIsUsableGatesOnlyPersonalVoices() {
        let system = StubVoice(voiceName: "Samantha", voiceLanguage: "en-US")
        let personal = StubVoice(voiceName: "Blaine", voiceLanguage: "en-US", isPersonal: true)

        XCTAssertTrue(VoiceCatalog.isUsable(system, personalVoicesAllowed: false))
        XCTAssertTrue(VoiceCatalog.isUsable(system, personalVoicesAllowed: true))
        XCTAssertFalse(VoiceCatalog.isUsable(personal, personalVoicesAllowed: false))
        XCTAssertTrue(VoiceCatalog.isUsable(personal, personalVoicesAllowed: true))
    }

    func testPreferredLanguageIdentifierNeverEmpty() {
        XCTAssertFalse(VoiceCatalog.preferredLanguageIdentifier().isEmpty)
    }
}
