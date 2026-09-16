//
//  VoiceCatalogTests.swift
//  Mi SpeaksTests
//
//  Voice-list policy: locale filtering, "Show All Languages", and Personal
//  Voice gating — all on stubs, independent of which voices the test host
//  has installed.
//

import XCTest
import AVFoundation
@testable import Mi_Speaks

private struct StubVoice: VoiceDescribing, Equatable {
    let voiceName: String
    let voiceLanguage: String
    var isPersonal: Bool = false
    var voiceQuality: AVSpeechSynthesisVoiceQuality = .default
}

@MainActor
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

// MARK: - Voice quality

extension VoiceCatalogTests {

    private var mixedQualityVoices: [StubVoice] {
        [
            // Alphabetically first, but the worst-sounding: on a device with
            // a Premium download this must NOT win the picker.
            StubVoice(voiceName: "Alex", voiceLanguage: "en-US", voiceQuality: .default),
            StubVoice(voiceName: "Zoe", voiceLanguage: "en-US", voiceQuality: .premium),
            StubVoice(voiceName: "Nicky", voiceLanguage: "en-US", voiceQuality: .enhanced),
            StubVoice(voiceName: "Bella", voiceLanguage: "en-US", voiceQuality: .default),
        ]
    }

    func testQualityRankOrdersPremiumAboveEnhancedAboveCompact() {
        XCTAssertGreaterThan(
            VoiceCatalog.qualityRank(.premium), VoiceCatalog.qualityRank(.enhanced)
        )
        XCTAssertGreaterThan(
            VoiceCatalog.qualityRank(.enhanced), VoiceCatalog.qualityRank(.default)
        )
    }

    func testQualityLabelsEveryTierIncludingCompact() {
        XCTAssertEqual(VoiceCatalog.qualityLabel(for: .premium), "Premium")
        XCTAssertEqual(VoiceCatalog.qualityLabel(for: .enhanced), "Enhanced")
        XCTAssertEqual(
            VoiceCatalog.qualityLabel(for: .default), "Compact",
            "the baseline tier is labelled too — an unbadged row reads as 'fine'"
        )
    }

    func testBetterVoicesSortAheadOfAlphabeticallyLuckierCompactVoices() {
        let result = VoiceCatalog.displayVoices(
            from: mixedQualityVoices, localeIdentifier: "en-US",
            showAllLanguages: false, personalVoicesAllowed: true
        )
        XCTAssertEqual(
            result.map(\.voiceName),
            ["Zoe", "Nicky", "Alex", "Bella"],
            "Premium then Enhanced then Compact; name breaks ties within a tier"
        )
    }

    func testQualitySortNeverOutranksTheUsersOwnLanguage() {
        let voices = [
            StubVoice(voiceName: "Zoe", voiceLanguage: "en-US", voiceQuality: .premium),
            StubVoice(voiceName: "Anna", voiceLanguage: "de-DE", voiceQuality: .default),
        ]
        let result = VoiceCatalog.displayVoices(
            from: voices, localeIdentifier: "de-DE",
            showAllLanguages: true, personalVoicesAllowed: true
        )
        XCTAssertEqual(
            result.map(\.voiceName), ["Anna", "Zoe"],
            "a Compact voice in the user's language still beats a foreign Premium one"
        )
    }

    func testHasHighQualityVoiceIsFalseOnAFreshCompactOnlyDevice() {
        let compactOnly = [
            StubVoice(voiceName: "Samantha", voiceLanguage: "en-US", voiceQuality: .default),
            StubVoice(voiceName: "Daniel", voiceLanguage: "en-GB", voiceQuality: .default),
        ]
        XCTAssertFalse(
            VoiceCatalog.hasHighQualityVoice(
                in: compactOnly, localeIdentifier: "en-US", personalVoicesAllowed: false
            ),
            "this is the out-of-the-box state that makes the app sound its worst"
        )
    }

    func testHasHighQualityVoiceCountsEnhancedAndPremiumAndPersonalVoices() {
        let enhanced = [StubVoice(voiceName: "Nicky", voiceLanguage: "en-US", voiceQuality: .enhanced)]
        XCTAssertTrue(VoiceCatalog.hasHighQualityVoice(
            in: enhanced, localeIdentifier: "en-US", personalVoicesAllowed: false
        ))

        let personal = [StubVoice(voiceName: "Blaine", voiceLanguage: "en-US", isPersonal: true)]
        XCTAssertTrue(
            VoiceCatalog.hasHighQualityVoice(
                in: personal, localeIdentifier: "en-US", personalVoicesAllowed: true
            ),
            "an authorized Personal Voice is already a good voice"
        )
        XCTAssertFalse(
            VoiceCatalog.hasHighQualityVoice(
                in: personal, localeIdentifier: "en-US", personalVoicesAllowed: false
            ),
            "an unauthorized personal voice cannot speak, so it does not count"
        )
    }

    func testHasHighQualityVoiceIgnoresOtherLanguages() {
        let foreignPremium = [
            StubVoice(voiceName: "Zoe", voiceLanguage: "en-US", voiceQuality: .premium),
            StubVoice(voiceName: "Anna", voiceLanguage: "de-DE", voiceQuality: .default),
        ]
        XCTAssertFalse(
            VoiceCatalog.hasHighQualityVoice(
                in: foreignPremium, localeIdentifier: "de-DE", personalVoicesAllowed: false
            ),
            "a German user is not helped by an English Premium voice"
        )
    }
}

/// Which system voice carries on when a Studio voice can't, with the screen off.
final class SystemFallbackVoiceTests: XCTestCase {

    private let voices: [StubVoice] = [
        StubVoice(voiceName: "Samantha", voiceLanguage: "en-US"),
        StubVoice(voiceName: "Ava", voiceLanguage: "en-US", voiceQuality: .premium),
        StubVoice(voiceName: "Daniel", voiceLanguage: "en-GB"),
        StubVoice(voiceName: "Serena", voiceLanguage: "en-GB", voiceQuality: .enhanced),
        StubVoice(voiceName: "Karen", voiceLanguage: "en-AU", voiceQuality: .premium),
        StubVoice(voiceName: "Blaine", voiceLanguage: "en-US", isPersonal: true, voiceQuality: .premium),
    ]

    /// The user's own system voice wins, whatever the Studio voice's accent.
    func testTheUsersOwnSystemVoiceIsUsed() {
        let voice = SystemFallbackVoice.choose(forStudio: "bm_george", preferred: "Samantha", from: voices)
        XCTAssertEqual(voice?.voiceName, "Samantha")
    }

    /// Including their Personal Voice, if that's what they chose.
    func testAChosenPersonalVoiceIsUsed() {
        let voice = SystemFallbackVoice.choose(forStudio: "af_heart", preferred: "Blaine", from: voices)
        XCTAssertEqual(voice?.voiceName, "Blaine")
    }

    /// Without one: the best voice in the Studio voice's accent.
    func testBestVoiceInTheSameAccent() {
        XCTAssertEqual(
            SystemFallbackVoice.choose(forStudio: "af_heart", preferred: nil, from: voices)?.voiceName, "Ava"
        )
        XCTAssertEqual(
            SystemFallbackVoice.choose(forStudio: "bm_george", preferred: nil, from: voices)?.voiceName, "Serena"
        )
    }

    /// A preference that's no longer installed is ignored, not fatal.
    func testAnUninstalledPreferenceFallsThrough() {
        let voice = SystemFallbackVoice.choose(forStudio: "bf_emma", preferred: "Moira", from: voices)
        XCTAssertEqual(voice?.voiceName, "Serena")
    }

    /// A Studio voice is never its own fallback, and nor is someone else's
    /// Personal Voice picked unasked.
    func testNeverAStudioVoiceOrAnUnchosenPersonalVoice() {
        let onlyThese = [
            StubVoice(voiceName: "Blaine", voiceLanguage: "en-US", isPersonal: true, voiceQuality: .premium),
            StubVoice(voiceName: "Fred", voiceLanguage: "en-US"),
        ]
        XCTAssertEqual(
            SystemFallbackVoice.choose(forStudio: "af_heart", preferred: "af_bella", from: onlyThese)?.voiceName,
            "Fred"
        )
    }

    /// No same-language voice falls back to the language, then to nothing.
    func testLanguageThenNothing() {
        let australianOnly = [StubVoice(voiceName: "Karen", voiceLanguage: "en-AU")]
        XCTAssertEqual(
            SystemFallbackVoice.choose(forStudio: "bm_george", preferred: nil, from: australianOnly)?.voiceName,
            "Karen"
        )
        let germanOnly = [StubVoice(voiceName: "Anna", voiceLanguage: "de-DE")]
        XCTAssertNil(SystemFallbackVoice.choose(forStudio: "bm_george", preferred: nil, from: germanOnly))
    }
}
