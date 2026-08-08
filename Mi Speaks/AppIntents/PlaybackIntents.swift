//
//  PlaybackIntents.swift
//  Mi Speaks
//
//  Play / Pause / Resume / SetVoice / SetSpeed — all chainable, all driving
//  the shared SpeakEasy engine the UI observes.
//

import AppIntents
import AVFoundation
import Foundation

enum MiSpeaksIntentError: Error, CustomLocalizedStringResourceConvertible {
    case speechNotFound
    case nothingToPlay
    case notSpeaking
    case notPaused
    case premiumRequired(feature: String)
    case voiceNotInstalled
    case invalidValue(reason: String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .speechNotFound:
            return "That speech could not be found."
        case .nothingToPlay:
            return "There is nothing to play. Import or write some text in Mi Speaks first."
        case .notSpeaking:
            return "Mi Speaks is not currently reading."
        case .notPaused:
            return "Mi Speaks is not paused."
        case .premiumRequired(let feature):
            return "\(feature) requires Mi Speaks Premium."
        case .voiceNotInstalled:
            return "That voice is not installed on this device."
        case .invalidValue(let reason):
            return "\(reason)"
        }
    }
}

/// The voice name the app currently has selected (shared with the UI).
func currentSelectedVoiceName() -> String {
    return UserDefaults.standard.string(forKey: SpeakEasy.selectedVoiceDefaultsKey) ?? ""
}

struct PlaySpeechIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Speech"
    static let description = IntentDescription(
        "Reads a saved speech aloud. With no speech specified, resumes the current one.",
        categoryName: "Playback"
    )

    @Parameter(title: "Speech", description: "The saved speech to read. Leave empty to resume the current speech.")
    var speech: SpeechEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Play \(\.$speech)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let engine = SpeakEasy.shared

        if let speech {
            guard engine.load(speechID: speech.id) else {
                throw MiSpeaksIntentError.speechNotFound
            }
        } else if engine.isPaused {
            engine.resume()
            return .result(dialog: "Resuming.")
        } else if engine.speech.isEmpty {
            // Fall back to the most recently read saved speech.
            guard let last = SpeechesManager.shared.speeches.first,
                  engine.load(speechID: last.id) else {
                throw MiSpeaksIntentError.nothingToPlay
            }
        }

        guard !engine.speech.isEmpty else {
            throw MiSpeaksIntentError.nothingToPlay
        }

        engine.fetchPersonalVoices()
        engine.speak(currentSelectedVoiceName())
        return .result(dialog: "Playing.")
    }
}

struct PauseSpeechIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Pause Speech"
    static let description = IntentDescription("Pauses the current reading.", categoryName: "Playback")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let engine = SpeakEasy.shared
        guard engine.isSpeaking else {
            throw MiSpeaksIntentError.notSpeaking
        }
        engine.pause()
        return .result(dialog: "Paused.")
    }
}

struct ResumeSpeechIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Resume Speech"
    static let description = IntentDescription("Resumes a paused reading.", categoryName: "Playback")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let engine = SpeakEasy.shared
        guard engine.isPaused else {
            throw MiSpeaksIntentError.notPaused
        }
        engine.resume()
        return .result(dialog: "Resuming.")
    }
}

struct SetVoiceIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Voice"
    static let description = IntentDescription(
        "Chooses the voice Mi Speaks reads with, by name.",
        categoryName: "Settings"
    )

    @Parameter(title: "Voice")
    var voice: VoiceEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Set voice to \(\.$voice)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard voice.avVoice() != nil else {
            throw MiSpeaksIntentError.voiceNotInstalled
        }
        UserDefaults.standard.set(voice.name, forKey: SpeakEasy.selectedVoiceDefaultsKey)
        // Take effect immediately: a running read restarts the current
        // sentence in the new voice instead of waiting for stop + replay.
        SpeakEasy.shared.applyVoiceChange(named: voice.name)
        return .result(dialog: "Voice set to \(voice.name).")
    }
}

struct SetSpeedIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Playback Speed"
    static let description = IntentDescription(
        "Sets the reading speed (0.5x to 2x).",
        categoryName: "Settings"
    )

    @Parameter(title: "Speed", description: "Reading rate multiplier from 0.5 to 2.0.", default: 1.0)
    var speed: Double

    static var parameterSummary: some ParameterSummary {
        Summary("Set playback speed to \(\.$speed)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard TTSRenderer.rateRange.contains(Float(speed)) else {
            throw MiSpeaksIntentError.invalidValue(reason: String(localized: "Playback speed must be between 0.5 and 2.0."))
        }
        let engine = SpeakEasy.shared
        engine.turbo = false
        engine.playbackSpeed = Float(speed)
        return .result(dialog: "Playback speed set to \(String(format: "%.2g", speed))x.")
    }
}
