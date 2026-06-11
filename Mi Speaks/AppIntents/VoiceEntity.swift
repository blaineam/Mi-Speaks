//
//  VoiceEntity.swift
//  Mi Speaks
//
//  Dynamic App Intents entity over AVSpeechSynthesisVoice.speechVoices() so
//  shortcuts can pick a voice BY NAME ("Samantha", "Daniel", ...).
//

import AppIntents
import AVFoundation
import Foundation

struct VoiceEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Voice")
    static let defaultQuery = VoiceEntityQuery()

    /// AVSpeechSynthesisVoice.identifier — stable across launches.
    var id: String
    var name: String
    var language: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(language)")
    }

    static func from(_ voice: AVSpeechSynthesisVoice) -> VoiceEntity {
        return VoiceEntity(id: voice.identifier, name: voice.name, language: voice.language)
    }

    /// The backing AVFoundation voice, if still installed.
    func avVoice() -> AVSpeechSynthesisVoice? {
        return AVSpeechSynthesisVoice(identifier: id)
    }

    /// All installed voices (dynamic — reflects downloads/deletions).
    static func allInstalled() -> [VoiceEntity] {
        return AVSpeechSynthesisVoice.speechVoices()
            .map(VoiceEntity.from)
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

struct VoiceEntityQuery: EntityQuery, EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [VoiceEntity] {
        let all = VoiceEntity.allInstalled()
        return identifiers.compactMap { id in all.first { $0.id == id } }
    }

    func suggestedEntities() async throws -> [VoiceEntity] {
        // Suggest voices matching the user's preferred language first.
        let preferred = UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first ?? "en"
        let all = VoiceEntity.allInstalled()
        let matching = all.filter { $0.language.contains(preferred) }
        return matching.isEmpty ? all : matching
    }

    /// Voice lookup BY NAME (case-insensitive, partial matches allowed).
    func entities(matching string: String) async throws -> [VoiceEntity] {
        let needle = string.lowercased()
        return VoiceEntity.allInstalled().filter { $0.name.lowercased().contains(needle) }
    }
}
