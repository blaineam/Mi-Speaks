//
//  SpeechEntity.swift
//  Mi Speaks
//
//  App Intents entity representing a saved speech, indexed into Spotlight
//  (IndexedEntity) and usable as a chainable parameter/return value.
//

import AppIntents
import CoreSpotlight
import Foundation

struct SpeechEntity: AppEntity, IndexedEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Speech")
    static let defaultQuery = SpeechEntityQuery()

    var id: UUID
    var title: String
    var progressPercentage: Int

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: "\(progressPercentage)% read"
        )
    }

    var attributeSet: CSSearchableItemAttributeSet {
        let attributes = CSSearchableItemAttributeSet(contentType: .text)
        attributes.title = title
        attributes.contentDescription = "\(progressPercentage)% read"
        return attributes
    }

    static func from(_ speech: Speech) -> SpeechEntity {
        let text = ADadta.shared.string("Mi-Speaks-Speech-" + speech.id.uuidString) ?? ""
        return SpeechEntity(
            id: speech.id,
            title: SpeechIndexer.title(for: text),
            progressPercentage: speech.playbackPercentage
        )
    }

    /// Full text body of this speech, or nil if missing from storage.
    func text() -> String? {
        return ADadta.shared.string("Mi-Speaks-Speech-" + id.uuidString)
    }
}

struct SpeechEntityQuery: EntityQuery, EntityStringQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [SpeechEntity] {
        return identifiers.compactMap { id in
            SpeechesManager.shared.getSpeech(id: id).map(SpeechEntity.from)
        }
    }

    @MainActor
    func suggestedEntities() async throws -> [SpeechEntity] {
        return SpeechesManager.shared.speeches.map(SpeechEntity.from)
    }

    @MainActor
    func entities(matching string: String) async throws -> [SpeechEntity] {
        let needle = string.lowercased()
        return SpeechesManager.shared.speeches.compactMap { speech in
            guard let text = ADadta.shared.string("Mi-Speaks-Speech-" + speech.id.uuidString) else {
                return nil
            }
            // Match against the title and the leading body of the speech.
            guard text.prefix(SpeechIndexer.maxIndexedContentLength).lowercased().contains(needle) else {
                return nil
            }
            return SpeechEntity.from(speech)
        }
    }
}
