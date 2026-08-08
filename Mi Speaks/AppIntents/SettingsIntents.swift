//
//  SettingsIntents.swift
//  Mi Speaks
//
//  GetSetting / SetSetting over a curated allowlist catalog. Mi Speaks holds
//  no secrets today (no tokens, passwords, or keys), but the catalog is the
//  single enforcement point: a setting that is not listed — or listed as not
//  gettable/settable — can never be read or written by an intent.
//

import AppIntents
import AVFoundation
import Foundation

enum MiSpeaksSetting: String, AppEnum {
    case playbackSpeed
    case turboMode
    case selectedVoice
    case premiumStatus

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Setting")
    static let caseDisplayRepresentations: [MiSpeaksSetting: DisplayRepresentation] = [
        .playbackSpeed: "Playback Speed",
        .turboMode: "Turbo Mode",
        .selectedVoice: "Selected Voice",
        .premiumStatus: "Premium Status",
    ]
}

/// Curated settings catalog. Anything not in here is invisible to intents;
/// secret-class values must never be added with `isGettable: true`.
enum SettingsCatalog {
    struct Entry {
        let isGettable: Bool
        let isSettable: Bool
    }

    static let entries: [MiSpeaksSetting: Entry] = [
        .playbackSpeed: Entry(isGettable: true, isSettable: true),
        .turboMode: Entry(isGettable: true, isSettable: true),
        .selectedVoice: Entry(isGettable: true, isSettable: true),
        // Entitlement state is informational only — never settable.
        .premiumStatus: Entry(isGettable: true, isSettable: false),
    ]

    @MainActor
    static func currentValue(of setting: MiSpeaksSetting) throws -> String {
        guard entries[setting]?.isGettable == true else {
            throw MiSpeaksIntentError.invalidValue(reason: String(localized: "That setting cannot be read."))
        }
        switch setting {
        case .playbackSpeed:
            return String(format: "%.2g", SpeakEasy.shared.playbackSpeed)
        case .turboMode:
            return SpeakEasy.shared.turbo ? "on" : "off"
        case .selectedVoice:
            let name = currentSelectedVoiceName()
            return name.isEmpty ? "System Default" : name
        case .premiumStatus:
            return EntitlementManager.userDefaults.bool(forKey: "hasPremium") ? "active" : "inactive"
        }
    }

    @MainActor
    static func apply(_ value: String, to setting: MiSpeaksSetting) throws {
        guard entries[setting]?.isSettable == true else {
            throw MiSpeaksIntentError.invalidValue(reason: String(localized: "That setting cannot be changed."))
        }
        switch setting {
        case .playbackSpeed:
            guard let speed = Float(value), TTSRenderer.rateRange.contains(speed) else {
                throw MiSpeaksIntentError.invalidValue(reason: String(localized: "Playback speed must be a number between 0.5 and 2.0."))
            }
            SpeakEasy.shared.turbo = false
            SpeakEasy.shared.playbackSpeed = speed
        case .turboMode:
            switch value.lowercased() {
            case "on", "true", "yes", "1":
                SpeakEasy.shared.playbackSpeed = 1.0
                SpeakEasy.shared.turbo = true
            case "off", "false", "no", "0":
                SpeakEasy.shared.turbo = false
            default:
                throw MiSpeaksIntentError.invalidValue(reason: String(localized: "Turbo mode must be on or off."))
            }
        case .selectedVoice:
            guard let match = AVSpeechSynthesisVoice.speechVoices()
                .first(where: { $0.name.localizedCaseInsensitiveCompare(value) == .orderedSame }) else {
                throw MiSpeaksIntentError.voiceNotInstalled
            }
            UserDefaults.standard.set(match.name, forKey: SpeakEasy.selectedVoiceDefaultsKey)
        case .premiumStatus:
            // Unreachable: catalog marks this not settable.
            throw MiSpeaksIntentError.invalidValue(reason: String(localized: "Premium status cannot be changed."))
        }
    }
}

struct GetSettingIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Setting"
    static let description = IntentDescription(
        "Reads a Mi Speaks setting (playback speed, turbo mode, selected voice, premium status).",
        categoryName: "Settings"
    )

    @Parameter(title: "Setting")
    var setting: MiSpeaksSetting

    static var parameterSummary: some ParameterSummary {
        Summary("Get \(\.$setting)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let value = try SettingsCatalog.currentValue(of: setting)
        let name = MiSpeaksSetting.caseDisplayRepresentations[setting]?.title ?? "Setting"
        return .result(value: value, dialog: "\(name) is \(value).")
    }
}

struct SetSettingIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Setting"
    static let description = IntentDescription(
        "Changes a Mi Speaks setting (playback speed, turbo mode, selected voice).",
        categoryName: "Settings"
    )

    @Parameter(title: "Setting")
    var setting: MiSpeaksSetting

    @Parameter(title: "Value", description: "The new value, e.g. 1.5 for speed, on/off for turbo, or a voice name.")
    var value: String

    static var parameterSummary: some ParameterSummary {
        Summary("Set \(\.$setting) to \(\.$value)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try SettingsCatalog.apply(value, to: setting)
        let name = MiSpeaksSetting.caseDisplayRepresentations[setting]?.title ?? "Setting"
        let newValue = try SettingsCatalog.currentValue(of: setting)
        return .result(dialog: "\(name) set to \(newValue).")
    }
}
