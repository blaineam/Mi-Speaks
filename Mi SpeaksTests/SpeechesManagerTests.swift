//
//  SpeechesManagerTests.swift
//  Mi SpeaksTests
//
//  Created by Claude Code on 12/29/24.
//

import XCTest
@testable import Mi_Speaks

@MainActor
final class SpeechesManagerTests: XCTestCase {

    var speechesManager: SpeechesManager!

    override func setUpWithError() throws {
        speechesManager = SpeechesManager()
        // Clear any existing speeches for clean test state
        while !speechesManager.speeches.isEmpty {
            speechesManager.remove(at: 0)
        }
    }

    override func tearDownWithError() throws {
        // Clean up test data
        while !speechesManager.speeches.isEmpty {
            speechesManager.remove(at: 0)
        }
        speechesManager = nil
    }

    // MARK: - Speech Model Tests

    func testSpeechInitialization() {
        let speech = Speech(length: 100)

        XCTAssertNotNil(speech.id)
        XCTAssertEqual(speech.length, 100)
        XCTAssertEqual(speech.playbackPosition, 0)
    }

    func testSpeechPlaybackPercentageZeroLength() {
        let speech = Speech(length: 0, playbackPosition: 0)
        XCTAssertEqual(speech.playbackPercentage, 0)
    }

    func testSpeechPlaybackPercentageAtStart() {
        let speech = Speech(length: 100, playbackPosition: 0)
        XCTAssertEqual(speech.playbackPercentage, 0)
    }

    func testSpeechPlaybackPercentageAtMiddle() {
        let speech = Speech(length: 100, playbackPosition: 50)
        XCTAssertEqual(speech.playbackPercentage, 50)
    }

    func testSpeechPlaybackPercentageAtEnd() {
        let speech = Speech(length: 100, playbackPosition: 100)
        XCTAssertEqual(speech.playbackPercentage, 100)
    }

    func testSpeechCodable() throws {
        let original = Speech(length: 150, playbackPosition: 75)

        let encoder = PropertyListEncoder()
        let data = try encoder.encode(original)

        let decoder = PropertyListDecoder()
        let decoded = try decoder.decode(Speech.self, from: data)

        XCTAssertEqual(decoded.id, original.id)
        XCTAssertEqual(decoded.length, original.length)
        XCTAssertEqual(decoded.playbackPosition, original.playbackPosition)
    }

    // MARK: - Add Speech Tests

    func testAddSpeech() {
        let testContent = "Test speech content for testing."
        let speech = speechesManager.add(speech: testContent)

        XCTAssertEqual(speech.length, testContent.count)
        XCTAssertEqual(speechesManager.speeches.count, 1)
        XCTAssertEqual(speechesManager.speeches.first?.id, speech.id)
    }

    func testAddMultipleSpeeches() {
        let speech1 = speechesManager.add(speech: "First speech")
        let speech2 = speechesManager.add(speech: "Second speech")
        let speech3 = speechesManager.add(speech: "Third speech")

        XCTAssertEqual(speechesManager.speeches.count, 3)
        XCTAssertTrue(speechesManager.speeches.contains { $0.id == speech1.id })
        XCTAssertTrue(speechesManager.speeches.contains { $0.id == speech2.id })
        XCTAssertTrue(speechesManager.speeches.contains { $0.id == speech3.id })
    }

    func testAddEmptySpeech() {
        let speech = speechesManager.add(speech: "")

        XCTAssertEqual(speech.length, 0)
        XCTAssertEqual(speechesManager.speeches.count, 1)
    }

    func testAddLongSpeech() {
        let longContent = String(repeating: "Hello world. ", count: 1000)
        let speech = speechesManager.add(speech: longContent)

        XCTAssertEqual(speech.length, longContent.count)
    }

    // MARK: - Remove Speech Tests

    func testRemoveAtIndex() {
        let speech1 = speechesManager.add(speech: "First")
        _ = speechesManager.add(speech: "Second")

        speechesManager.remove(at: 0)

        XCTAssertEqual(speechesManager.speeches.count, 1)
        XCTAssertFalse(speechesManager.speeches.contains { $0.id == speech1.id })
    }

    func testRemoveById() {
        let speech1 = speechesManager.add(speech: "First")
        let speech2 = speechesManager.add(speech: "Second")

        speechesManager.remove(id: speech1.id)

        XCTAssertEqual(speechesManager.speeches.count, 1)
        XCTAssertFalse(speechesManager.speeches.contains { $0.id == speech1.id })
        XCTAssertTrue(speechesManager.speeches.contains { $0.id == speech2.id })
    }

    func testRemoveLastSpeech() {
        let speech = speechesManager.add(speech: "Only speech")

        speechesManager.remove(id: speech.id)

        XCTAssertEqual(speechesManager.speeches.count, 0)
    }

    func testRemoveNonexistentId() {
        _ = speechesManager.add(speech: "Existing speech")
        let fakeId = UUID()

        speechesManager.remove(id: fakeId)

        // Should not crash and count should remain the same
        XCTAssertEqual(speechesManager.speeches.count, 1)
    }

    // MARK: - Update Speech Tests

    func testUpdateSpeechAtIndex() {
        _ = speechesManager.add(speech: "Original content")
        let newContent = "Updated content that is longer"

        speechesManager.update(at: 0, speech: newContent)

        XCTAssertEqual(speechesManager.speeches[0].length, newContent.count)
    }

    func testUpdatePlaybackPositionAtIndex() {
        _ = speechesManager.add(speech: "Test content")

        speechesManager.update(at: 0, playbackPosition: 50)

        XCTAssertEqual(speechesManager.speeches[0].playbackPosition, 50)
    }

    func testUpdateSpeechById() {
        let speech = speechesManager.add(speech: "Original")
        let newContent = "Updated content"

        speechesManager.update(id: speech.id, speech: newContent)

        let updated = speechesManager.getSpeech(id: speech.id)
        XCTAssertEqual(updated?.length, newContent.count)
    }

    func testUpdatePlaybackPositionById() {
        let speech = speechesManager.add(speech: "Test content")

        speechesManager.update(id: speech.id, playbackPosition: 25)

        let updated = speechesManager.getSpeech(id: speech.id)
        XCTAssertEqual(updated?.playbackPosition, 25)
    }

    func testUpdateNonexistentIdAddsNew() {
        let fakeId = UUID()
        let content = "New content"

        speechesManager.update(id: fakeId, speech: content)

        // Should add new speech since ID doesn't exist
        XCTAssertEqual(speechesManager.speeches.count, 1)
    }

    func testUpdatePlaybackPositionNonexistentId() {
        let fakeId = UUID()

        // Should not crash when ID doesn't exist
        speechesManager.update(id: fakeId, playbackPosition: 100)

        XCTAssertEqual(speechesManager.speeches.count, 0)
    }

    // MARK: - Get Speech Tests

    func testGetAtIndex() {
        let speech = speechesManager.add(speech: "Test content")

        let retrieved = speechesManager.get(at: 0)

        XCTAssertEqual(retrieved.id, speech.id)
    }

    func testFindById() {
        _ = speechesManager.add(speech: "First")
        let speech2 = speechesManager.add(speech: "Second")
        _ = speechesManager.add(speech: "Third")

        let index = speechesManager.find(id: speech2.id)

        XCTAssertEqual(index, 1)
    }

    func testFindByIdNotFound() {
        _ = speechesManager.add(speech: "Test")
        let fakeId = UUID()

        let index = speechesManager.find(id: fakeId)

        XCTAssertNil(index)
    }

    func testGetSpeechById() {
        let speech = speechesManager.add(speech: "Test content")

        let retrieved = speechesManager.getSpeech(id: speech.id)

        XCTAssertNotNil(retrieved)
        XCTAssertEqual(retrieved?.id, speech.id)
    }

    func testGetSpeechByIdNotFound() {
        _ = speechesManager.add(speech: "Test")
        let fakeId = UUID()

        let retrieved = speechesManager.getSpeech(id: fakeId)

        XCTAssertNil(retrieved)
    }

    // MARK: - Selected Speech Tests

    func testSelectedSpeechInitiallyNil() {
        XCTAssertNil(speechesManager.selectedSpeach)
    }

    func testSetSelectedSpeech() {
        _ = speechesManager.add(speech: "Test")

        speechesManager.selectedSpeach = 0

        XCTAssertEqual(speechesManager.selectedSpeach, 0)
    }

    // MARK: - Edge Cases

    func testSpeechWithSpecialCharacters() {
        let content = "Hello! @#$%^&*() Test 123. What's up? I'm fine."
        let speech = speechesManager.add(speech: content)

        XCTAssertEqual(speech.length, content.count)
    }

    func testSpeechWithUnicode() {
        let content = "Hello World 42"
        let speech = speechesManager.add(speech: content)

        XCTAssertEqual(speech.length, content.count)
    }

    func testSpeechWithNewlines() {
        let content = "Line 1\nLine 2\nLine 3"
        let speech = speechesManager.add(speech: content)

        XCTAssertEqual(speech.length, content.count)
    }

    func testMultipleOperationsSequence() {
        // Add
        let speech1 = speechesManager.add(speech: "First speech")
        let speech2 = speechesManager.add(speech: "Second speech")

        // Update
        speechesManager.update(id: speech1.id, playbackPosition: 10)

        // Remove
        speechesManager.remove(id: speech2.id)

        // Verify final state
        XCTAssertEqual(speechesManager.speeches.count, 1)
        XCTAssertEqual(speechesManager.speeches.first?.playbackPosition, 10)
    }
}
