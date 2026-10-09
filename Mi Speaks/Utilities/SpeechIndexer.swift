//
//  SpeechIndexer.swift
//  Mi Speaks
//
//  Indexes speech content into Core Spotlight so users can find a speech by
//  its words and jump straight back into playback.
//

import CoreSpotlight
import Foundation
import UniformTypeIdentifiers

/// Abstraction over `CSSearchableIndex` so tests can run hermetically
/// without touching the real on-device Spotlight index.
protocol SearchableIndexing {
    func indexItems(_ items: [CSSearchableItem], completion: (@Sendable (Error?) -> Void)?)
    func deleteItems(withIdentifiers identifiers: [String], completion: (@Sendable (Error?) -> Void)?)
    func deleteItems(withDomainIdentifiers domainIdentifiers: [String], completion: (@Sendable (Error?) -> Void)?)
}

extension CSSearchableIndex: SearchableIndexing {
    func indexItems(_ items: [CSSearchableItem], completion: (@Sendable (Error?) -> Void)?) {
        indexSearchableItems(items, completionHandler: completion)
    }

    func deleteItems(withIdentifiers identifiers: [String], completion: (@Sendable (Error?) -> Void)?) {
        deleteSearchableItems(withIdentifiers: identifiers, completionHandler: completion)
    }

    func deleteItems(withDomainIdentifiers domainIdentifiers: [String], completion: (@Sendable (Error?) -> Void)?) {
        deleteSearchableItems(withDomainIdentifiers: domainIdentifiers, completionHandler: completion)
    }
}

/// Index that drops everything — used as the shared default under XCTest.
final class NoOpSearchableIndex: SearchableIndexing {
    func indexItems(_ items: [CSSearchableItem], completion: (@Sendable (Error?) -> Void)?) {
        completion?(nil)
    }

    func deleteItems(withIdentifiers identifiers: [String], completion: (@Sendable (Error?) -> Void)?) {
        completion?(nil)
    }

    func deleteItems(withDomainIdentifiers domainIdentifiers: [String], completion: (@Sendable (Error?) -> Void)?) {
        completion?(nil)
    }
}

final class SpeechIndexer {
    nonisolated(unsafe) static let shared = SpeechIndexer()

    static let domainIdentifier = "com.blaineam.Mi-Speaks.speeches"

    /// Cap on how much of a speech's text is placed into the Spotlight index.
    /// Speeches can be up to 500k characters; Spotlight only needs enough to
    /// match searches, not the full document.
    static let maxIndexedContentLength = 12_000

    /// Engine-level privacy gate. Mi Speaks currently has no hidden/private
    /// speech concept, so everything is indexable by default — but all
    /// indexing flows through this single predicate so a future privacy rule
    /// (e.g. a per-speech "private" flag) only has to change this closure.
    var shouldIndex: (_ id: UUID, _ text: String) -> Bool = { _, _ in true }

    /// Injectable index for tests.
    var index: SearchableIndexing

    init(index: SearchableIndexing? = nil) {
        // Under XCTest the shared indexer no-ops so the simulator's real
        // Spotlight index never sees test data; tests inject mock indexes.
        if let index {
            self.index = index
        } else if NSClassFromString("XCTestCase") != nil {
            self.index = NoOpSearchableIndex()
        } else if Self.isUITest {
            // UI tests seed fixtures; keep them out of Spotlight too.
            self.index = NoOpSearchableIndex()
        } else {
            self.index = CSSearchableIndex.default()
        }
    }

    private static var isUITest: Bool {
        #if DEBUG
        return UITestMode.isActive
        #else
        return false
        #endif
    }

    static func title(for text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Empty Speech" }
        let firstLine = trimmed.components(separatedBy: .newlines).first ?? trimmed
        return String(firstLine.prefix(60))
    }

    func makeItem(id: UUID, text: String) -> CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: UTType.text)
        attributes.title = Self.title(for: text)
        let capped = String(text.prefix(Self.maxIndexedContentLength))
        attributes.contentDescription = String(capped.prefix(300))
        attributes.textContent = capped
        let item = CSSearchableItem(
            uniqueIdentifier: id.uuidString,
            domainIdentifier: Self.domainIdentifier,
            attributeSet: attributes
        )
        item.associateAppEntity(
            SpeechEntity(id: id, title: Self.title(for: text), progressPercentage: 0),
            priority: 1
        )
        return item
    }

    /// Index (or re-index) one speech. Called on create and on every edit.
    func indexSpeech(id: UUID, text: String) {
        guard shouldIndex(id, text) else {
            // If the gate says no, make sure any stale entry is removed.
            removeSpeech(id: id)
            return
        }
        index.indexItems([makeItem(id: id, text: text)]) { error in
            if let error {
                Swift.print("Spotlight index error: \(error)")
            }
        }
    }

    /// Remove a speech from the index. Called on delete.
    func removeSpeech(id: UUID) {
        index.deleteItems(withIdentifiers: [id.uuidString]) { error in
            if let error {
                Swift.print("Spotlight delete error: \(error)")
            }
        }
    }

    /// Drop everything this app has indexed (used if the user wipes data).
    func removeAll() {
        index.deleteItems(withDomainIdentifiers: [Self.domainIdentifier]) { error in
            if let error {
                Swift.print("Spotlight delete-all error: \(error)")
            }
        }
    }

    /// Re-index every saved speech (used on launch to heal missing entries).
    func reindexAll(speeches: [Speech], textProvider: (UUID) -> String?) {
        var items: [CSSearchableItem] = []
        for speech in speeches {
            guard let text = textProvider(speech.id), shouldIndex(speech.id, text) else { continue }
            items.append(makeItem(id: speech.id, text: text))
        }
        guard !items.isEmpty else { return }
        index.indexItems(items) { error in
            if let error {
                Swift.print("Spotlight reindex error: \(error)")
            }
        }
    }
}
