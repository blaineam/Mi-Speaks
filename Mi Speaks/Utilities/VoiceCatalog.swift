//
//  VoiceCatalog.swift
//  Mi Speaks
//
//  Pure, testable voice-list policy shared by the iPhone voice picker, the
//  watch voice picker, and playback voice resolution:
//
//  - Locale filtering: pickers show voices for the user's language (en-* for
//    an en-US user) unless "Show All Languages" is on.
//  - Voice quality: iOS ships only Compact (.default) voices with the OS.
//    Enhanced and Premium voices are free opt-in downloads that most users
//    never discover, so a fresh device makes the app sound far worse than it
//    can. Pickers therefore rank by quality (Premium → Enhanced → Compact)
//    and label it, and `hasHighQualityVoice` drives the one-time nudge.
//  - Personal Voice gating: personal voices are listed/used ONLY when
//    AVSpeechSynthesizer reports .authorized on THIS device. Authorization is
//    per-device and watchOS reports .unsupported, so an unauthorized personal
//    voice must never be shown — selecting one silently falls back to a
//    system voice, which reads as "shows my voice but never speaks with it".
//
//  Compiled into both the iOS app and the watch app. The filtering logic is
//  generic over VoiceDescribing so tests can drive it with stubs (no
//  dependency on which voices a test host has installed).
//

import AVFoundation
import Foundation

/// The properties of a voice that list policy needs — lets tests use stubs.
protocol VoiceDescribing {
    var voiceName: String { get }
    var voiceLanguage: String { get }
    var isPersonal: Bool { get }
    /// How good this voice actually sounds: `.default` is the Compact voice
    /// the OS preinstalls, `.enhanced` / `.premium` are the downloads.
    var voiceQuality: AVSpeechSynthesisVoiceQuality { get }
}

extension VoiceDescribing {
    /// Voices that don't report a quality are treated as Compact — the
    /// pessimistic default, so a stub or a future voice type can never
    /// accidentally rank itself above a real Premium download.
    var voiceQuality: AVSpeechSynthesisVoiceQuality { .default }
}

extension AVSpeechSynthesisVoice: VoiceDescribing {
    var voiceName: String { name }
    var voiceLanguage: String { language }
    var isPersonal: Bool {
        if #available(iOS 17.0, watchOS 10.0, macCatalyst 17.0, *) {
            return voiceTraits.contains(.isPersonalVoice)
        }
        return false
    }
    var voiceQuality: AVSpeechSynthesisVoiceQuality { quality }
}

enum VoiceCatalog {

    /// "en" from "en-US" / "en_US" / "en". Empty input falls back to "en".
    static func languagePrefix(for localeIdentifier: String) -> String {
        let normalized = localeIdentifier.replacingOccurrences(of: "_", with: "-")
        let prefix = normalized.split(separator: "-").first.map(String.init) ?? ""
        return prefix.isEmpty ? "en" : prefix.lowercased()
    }

    /// The user's language identifier (e.g. "en-US"), from the same source
    /// the rest of the app uses.
    static func preferredLanguageIdentifier() -> String {
        return UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first
            ?? Locale.preferredLanguages.first
            ?? "en-US"
    }

    /// Sort weight for a quality tier. Higher is better; anything the OS
    /// adds in future sorts as Compact rather than jumping the queue.
    static func qualityRank(_ quality: AVSpeechSynthesisVoiceQuality) -> Int {
        switch quality {
        case .premium: return 2
        case .enhanced: return 1
        default: return 0
        }
    }

    /// The badge shown next to a voice name. Compact is labelled too — a row
    /// that admits it is the low-quality voice is what makes the upgrade
    /// nudge make sense.
    static func qualityLabel(for quality: AVSpeechSynthesisVoiceQuality) -> String {
        switch quality {
        case .premium: return String(localized: "Premium")
        case .enhanced: return String(localized: "Enhanced")
        default: return String(localized: "Compact")
        }
    }

    /// Whether this device already has something good to read with in the
    /// user's own language: an Enhanced/Premium download, or an authorized
    /// Personal Voice. False means the app is about to sound its worst, and
    /// the "better voices" guide is worth showing once.
    static func hasHighQualityVoice<V: VoiceDescribing>(
        in voices: [V],
        localeIdentifier: String,
        personalVoicesAllowed: Bool
    ) -> Bool {
        let prefix = languagePrefix(for: localeIdentifier)
        return voices.contains { voice in
            guard isUsable(voice, personalVoicesAllowed: personalVoicesAllowed) else { return false }
            guard languagePrefix(for: voice.voiceLanguage) == prefix else { return false }
            return voice.isPersonal || qualityRank(voice.voiceQuality) > 0
        }
    }

    /// True when a voice can actually produce speech on this device right
    /// now. Non-personal voices always can; personal voices only when the
    /// app holds Personal Voice authorization here.
    static func isUsable(_ voice: some VoiceDescribing, personalVoicesAllowed: Bool) -> Bool {
        return !voice.isPersonal || personalVoicesAllowed
    }

    /// Convenience over the live authorization status.
    static func isUsable(_ voice: AVSpeechSynthesisVoice) -> Bool {
        return isUsable(voice, personalVoicesAllowed: personalVoicesAuthorized)
    }

    /// Whether this device currently holds Personal Voice authorization.
    /// watchOS answers .unsupported, iOS only answers .authorized after
    /// requestPersonalVoiceAuthorization was granted ON THIS DEVICE.
    static var personalVoicesAuthorized: Bool {
        if #available(iOS 17.0, watchOS 10.0, macCatalyst 17.0, *) {
            return AVSpeechSynthesizer.personalVoiceAuthorizationStatus == .authorized
        }
        return false
    }

    /// Filter + order voices for a picker.
    ///
    /// - Unusable personal voices are ALWAYS dropped (never show a voice that
    ///   can't speak).
    /// - With `showAllLanguages` false, only voices matching the locale's
    ///   language prefix remain.
    /// - With `showAllLanguages` true, everything remains, local-language
    ///   voices first.
    /// - Within a language group, better-sounding voices come first
    ///   (Premium → Enhanced → Compact); ties sort by name. A fresh device
    ///   has only Compact voices, so this is a no-op there — it only matters
    ///   once the user has downloaded something good, and then it must not
    ///   be buried under an alphabetically luckier Compact voice.
    static func displayVoices<V: VoiceDescribing>(
        from voices: [V],
        localeIdentifier: String,
        showAllLanguages: Bool,
        personalVoicesAllowed: Bool
    ) -> [V] {
        let prefix = languagePrefix(for: localeIdentifier)
        let usable = voices.filter { isUsable($0, personalVoicesAllowed: personalVoicesAllowed) }

        func isLocal(_ voice: V) -> Bool {
            return languagePrefix(for: voice.voiceLanguage) == prefix
        }

        let kept = showAllLanguages ? usable : usable.filter(isLocal)
        return kept.sorted { a, b in
            let aLocal = isLocal(a)
            let bLocal = isLocal(b)
            if aLocal != bLocal { return aLocal }
            let aQuality = qualityRank(a.voiceQuality)
            let bQuality = qualityRank(b.voiceQuality)
            if aQuality != bQuality { return aQuality > bQuality }
            if a.voiceName != b.voiceName {
                return a.voiceName.localizedCaseInsensitiveCompare(b.voiceName) == .orderedAscending
            }
            return a.voiceLanguage < b.voiceLanguage
        }
    }
}
