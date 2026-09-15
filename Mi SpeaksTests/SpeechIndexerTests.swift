//
//  SpeechIndexerTests.swift
//  Mi SpeaksTests
//
//  Hermetic: uses a mock searchable index — never touches Spotlight.
//

import CoreSpotlight
import XCTest
@testable import Mi_Speaks

final class MockSearchableIndex: SearchableIndexing {
    var indexedItems: [CSSearchableItem] = []
    var deletedIdentifiers: [String] = []
    var deletedDomains: [String] = []

    func indexItems(_ items: [CSSearchableItem], completion: ((Error?) -> Void)?) {
        indexedItems.append(contentsOf: items)
        completion?(nil)
    }

    func deleteItems(withIdentifiers identifiers: [String], completion: ((Error?) -> Void)?) {
        deletedIdentifiers.append(contentsOf: identifiers)
        completion?(nil)
    }

    func deleteItems(withDomainIdentifiers domainIdentifiers: [String], completion: ((Error?) -> Void)?) {
        deletedDomains.append(contentsOf: domainIdentifiers)
        completion?(nil)
    }
}

@MainActor
final class SpeechIndexerTests: XCTestCase {

    var mockIndex: MockSearchableIndex!
    var indexer: SpeechIndexer!

    override func setUp() async throws {
        try await super.setUp()
        mockIndex = MockSearchableIndex()
        indexer = SpeechIndexer(index: mockIndex)
    }

    override func tearDown() async throws {
        mockIndex = nil
        indexer = nil
        try await super.tearDown()
    }

    // MARK: - Title derivation

    func testTitleUsesFirstLineCapped() {
        let text = String(repeating: "a", count: 100) + "\nsecond line"
        let title = SpeechIndexer.title(for: text)
        XCTAssertEqual(title.count, 60)
        XCTAssertFalse(title.contains("second"))
    }

    func testTitleForEmptyText() {
        XCTAssertEqual(SpeechIndexer.title(for: "   \n "), "Empty Speech")
    }

    // MARK: - Indexing

    func testIndexSpeechCreatesItemWithCappedContent() {
        let id = UUID()
        let longText = String(repeating: "word ", count: 10_000) // 50k chars
        indexer.indexSpeech(id: id, text: longText)

        XCTAssertEqual(mockIndex.indexedItems.count, 1)
        let item = mockIndex.indexedItems[0]
        XCTAssertEqual(item.uniqueIdentifier, id.uuidString)
        XCTAssertEqual(item.domainIdentifier, SpeechIndexer.domainIdentifier)
        let textContent = item.attributeSet.textContent ?? ""
        XCTAssertEqual(textContent.count, SpeechIndexer.maxIndexedContentLength)
    }

    func testIndexedItemCarriesTitleAndDescription() {
        let id = UUID()
        indexer.indexSpeech(id: id, text: "Hello world. This is a test speech.")
        let attributes = mockIndex.indexedItems[0].attributeSet
        XCTAssertEqual(attributes.title, "Hello world. This is a test speech.")
        XCTAssertNotNil(attributes.contentDescription)
    }

    // MARK: - shouldIndex gate

    func testGateBlocksIndexingAndRemovesStaleEntry() {
        indexer.shouldIndex = { _, _ in false }
        let id = UUID()
        indexer.indexSpeech(id: id, text: "Private text")

        XCTAssertTrue(mockIndex.indexedItems.isEmpty, "Gated speech must not be indexed")
        XCTAssertEqual(mockIndex.deletedIdentifiers, [id.uuidString], "Gated speech must be removed from the index")
    }

    func testGateReceivesIdAndText() {
        var seenID: UUID?
        var seenText: String?
        indexer.shouldIndex = { id, text in
            seenID = id
            seenText = text
            return true
        }
        let id = UUID()
        indexer.indexSpeech(id: id, text: "gate check")
        XCTAssertEqual(seenID, id)
        XCTAssertEqual(seenText, "gate check")
    }

    func testGateDefaultsToIndexEverything() {
        XCTAssertTrue(indexer.shouldIndex(UUID(), "anything"))
    }

    // MARK: - Deletion

    func testRemoveSpeechDeletesIdentifier() {
        let id = UUID()
        indexer.removeSpeech(id: id)
        XCTAssertEqual(mockIndex.deletedIdentifiers, [id.uuidString])
    }

    func testRemoveAllDeletesDomain() {
        indexer.removeAll()
        XCTAssertEqual(mockIndex.deletedDomains, [SpeechIndexer.domainIdentifier])
    }

    // MARK: - Reindex

    func testReindexAllIndexesOnlyGatedSpeechesWithText() {
        let visible = Speech(id: UUID(), length: 10)
        let gated = Speech(id: UUID(), length: 10)
        let missing = Speech(id: UUID(), length: 10)

        indexer.shouldIndex = { id, _ in id != gated.id }
        indexer.reindexAll(speeches: [visible, gated, missing]) { id in
            if id == missing.id { return nil }
            return "Some content for \(id.uuidString)"
        }

        XCTAssertEqual(mockIndex.indexedItems.count, 1)
        XCTAssertEqual(mockIndex.indexedItems[0].uniqueIdentifier, visible.id.uuidString)
    }

    func testSharedIndexerNoOpsUnderTests() {
        // The shared instance must use the no-op index in test runs so the
        // simulator's real Spotlight index is never polluted.
        XCTAssertTrue(SpeechIndexer.shared.index is NoOpSearchableIndex)
    }
}
