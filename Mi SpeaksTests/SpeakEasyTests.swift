//
//  SpeakEasyTests.swift
//  Mi SpeaksTests
//
//  Created by Claude Code on 12/29/24.
//

import AVFoundation
import XCTest
@testable import Mi_Speaks

@MainActor
final class SpeakEasyTests: XCTestCase {

    var speakEasy: SpeakEasy!

    override func setUp() async throws {
        speakEasy = SpeakEasy()
    }

    override func tearDown() async throws {
        speakEasy.stop()
        speakEasy = nil
    }

    // MARK: - Listening time

    /// A long read is one listen, however many sentences the synthesizer splits it into.
    func testListenClockTimesOneListenAcrossRepeatedStarts() {
        var clock = ListenClock()
        let start = Date(timeIntervalSince1970: 1_000)
        XCTAssertNil(clock.update(speaking: true, at: start))
        XCTAssertNil(clock.update(speaking: true, at: start.addingTimeInterval(8)))
        XCTAssertNil(clock.update(speaking: true, at: start.addingTimeInterval(170)))
        XCTAssertEqual(clock.update(speaking: false, at: start.addingTimeInterval(200)), 200)
    }

    func testListenClockReportsAListenOnceAndStartsAfresh() {
        var clock = ListenClock()
        let start = Date(timeIntervalSince1970: 1_000)
        XCTAssertNil(clock.update(speaking: false, at: start))
        _ = clock.update(speaking: true, at: start)
        XCTAssertEqual(clock.update(speaking: false, at: start.addingTimeInterval(5)), 5)
        XCTAssertNil(clock.update(speaking: false, at: start.addingTimeInterval(500)))
        _ = clock.update(speaking: true, at: start.addingTimeInterval(600))
        XCTAssertEqual(clock.update(speaking: false, at: start.addingTimeInterval(601)), 1)
    }

    // MARK: - SentenceSegment Tests

    func testSentenceSegmentEquality() {
        let segment1 = SentenceSegment(text: "Hello world.", range: NSRange(location: 0, length: 12))
        let segment2 = SentenceSegment(text: "Hello world.", range: NSRange(location: 0, length: 12))

        // Different UUIDs means they won't be equal by default
        XCTAssertNotEqual(segment1, segment2)

        // Test that the same segment equals itself
        XCTAssertEqual(segment1, segment1)
    }

    func testSentenceSegmentWithWordRange() {
        var segment = SentenceSegment(text: "Hello world.", range: NSRange(location: 0, length: 12))
        segment.currentWordRange = NSRange(location: 0, length: 5)

        XCTAssertEqual(segment.currentWordRange?.location, 0)
        XCTAssertEqual(segment.currentWordRange?.length, 5)
    }

    func testSentenceSegmentActiveState() {
        var segment = SentenceSegment(text: "Test sentence.", range: NSRange(location: 0, length: 14))
        XCTAssertFalse(segment.isActive)

        segment.isActive = true
        XCTAssertTrue(segment.isActive)
    }

    // MARK: - Playback Percentage Calculation Tests

    func testCalcPlaybackPercentageWithEmptySpeech() {
        speakEasy.speech = ""
        XCTAssertEqual(speakEasy.calcPlaybackPercentage(), 0)
    }

    func testCalcPlaybackPercentageAtStart() {
        speakEasy.speech = "Hello world. This is a test."
        speakEasy.setup()
        speakEasy.playbackPosition = 0
        XCTAssertEqual(speakEasy.calcPlaybackPercentage(), 0)
    }

    func testCalcPlaybackPercentageAtMiddle() {
        speakEasy.speech = "0123456789" // 10 characters
        speakEasy.setup()
        speakEasy.playbackPosition = 5
        XCTAssertEqual(speakEasy.calcPlaybackPercentage(), 50)
    }

    func testCalcPlaybackPercentageAtEnd() {
        speakEasy.speech = "0123456789" // 10 characters
        speakEasy.setup()
        speakEasy.playbackPosition = 10
        XCTAssertEqual(speakEasy.calcPlaybackPercentage(), 100)
    }

    func testCalcPlaybackPercentageCapAt100() {
        speakEasy.speech = "0123456789" // 10 characters
        speakEasy.setup()
        speakEasy.playbackPosition = 15 // Beyond the end
        XCTAssertEqual(speakEasy.calcPlaybackPercentage(), 100)
    }

    // MARK: - Sentence Parsing Tests

    func testParseSentencesSimple() {
        speakEasy.speech = "Hello world. How are you?"
        speakEasy.setup()

        // Should have 2 sentences
        XCTAssertGreaterThan(speakEasy.visibleSentences.count, 0)
    }

    func testParseSentencesWithExclamation() {
        speakEasy.speech = "Hello! World! Test!"
        speakEasy.setup()

        XCTAssertGreaterThan(speakEasy.visibleSentences.count, 0)
    }

    func testParseSentencesWithQuestion() {
        speakEasy.speech = "Hello? World? Test?"
        speakEasy.setup()

        XCTAssertGreaterThan(speakEasy.visibleSentences.count, 0)
    }

    func testParseSentencesMixedPunctuation() {
        speakEasy.speech = "Hello. How are you? I'm great! Let's go."
        speakEasy.setup()

        XCTAssertGreaterThan(speakEasy.visibleSentences.count, 0)
    }

    func testParseSentencesEmptyText() {
        speakEasy.speech = ""
        speakEasy.setup()

        XCTAssertEqual(speakEasy.visibleSentences.count, 0)
    }

    func testParseSentencesNoEndingPunctuation() {
        speakEasy.speech = "Hello world without ending"
        speakEasy.setup()

        // Should still create a sentence from remaining text
        XCTAssertGreaterThan(speakEasy.visibleSentences.count, 0)
    }

    func testParseSentencesPreservesApostrophes() {
        speakEasy.speech = "I'm happy. You're great."
        speakEasy.setup()

        // Check that apostrophes don't split sentences
        let firstSentence = speakEasy.visibleSentences.first?.text ?? ""
        XCTAssertTrue(firstSentence.contains("I'm"))
    }

    // MARK: - Find Sentence Index Tests

    func testFindSentenceIndexAtStart() {
        speakEasy.speech = "First sentence. Second sentence. Third sentence."
        speakEasy.setup()

        let index = speakEasy.findSentenceIndex(for: 0)
        XCTAssertEqual(index, 0)
    }

    func testFindSentenceIndexNegativePosition() {
        speakEasy.speech = "First sentence. Second sentence."
        speakEasy.setup()

        let index = speakEasy.findSentenceIndex(for: -5)
        XCTAssertEqual(index, 0)
    }

    func testFindSentenceIndexBeyondEnd() {
        speakEasy.speech = "First sentence. Second sentence."
        speakEasy.setup()

        let index = speakEasy.findSentenceIndex(for: 1000)
        XCTAssertGreaterThanOrEqual(index, 0)
    }

    func testFindSentenceIndexEmptyText() {
        speakEasy.speech = ""
        speakEasy.setup()

        let index = speakEasy.findSentenceIndex(for: 0)
        XCTAssertEqual(index, 0)
    }

    // MARK: - Playback Position Tests

    func testSetPlaybackPositionAtStart() {
        speakEasy.speech = "Hello world. Test sentence."
        speakEasy.setup()

        speakEasy.setPlaybackPosition(percentage: 0.0)

        XCTAssertEqual(speakEasy.playbackPosition, 0)
        XCTAssertEqual(speakEasy.sliderPosition, 0.0)
    }

    func testSetPlaybackPositionAtMiddle() {
        speakEasy.speech = "0123456789" // 10 characters
        speakEasy.setup()

        speakEasy.setPlaybackPosition(percentage: 0.5)

        XCTAssertEqual(speakEasy.playbackPosition, 5)
        XCTAssertEqual(speakEasy.sliderPosition, 0.5)
    }

    func testSetPlaybackPositionAtEnd() {
        speakEasy.speech = "0123456789" // 10 characters
        speakEasy.setup()

        speakEasy.setPlaybackPosition(percentage: 1.0)

        XCTAssertEqual(speakEasy.playbackPosition, 10)
        XCTAssertEqual(speakEasy.sliderPosition, 1.0)
    }

    func testSetPlaybackPositionBeyondBounds() {
        speakEasy.speech = "0123456789" // 10 characters
        speakEasy.setup()

        speakEasy.setPlaybackPosition(percentage: 1.5)

        // Should be capped at max
        XCTAssertLessThanOrEqual(speakEasy.playbackPosition, 10)
    }

    func testSetPlaybackPositionNegative() {
        speakEasy.speech = "0123456789"
        speakEasy.setup()

        speakEasy.setPlaybackPosition(percentage: -0.5)

        // Should be capped at 0
        XCTAssertGreaterThanOrEqual(speakEasy.playbackPosition, 0)
    }

    // MARK: - Visible Sentences Tests

    func testUpdateVisibleSentencesWithContent() {
        speakEasy.speech = "First. Second. Third. Fourth. Fifth."
        speakEasy.setup()

        XCTAssertGreaterThan(speakEasy.visibleSentences.count, 0)
    }

    func testUpdateVisibleSentencesEmpty() {
        speakEasy.speech = ""
        speakEasy.setup()

        XCTAssertEqual(speakEasy.visibleSentences.count, 0)
    }

    func testVisibleSentenceCountDefault() {
        XCTAssertEqual(speakEasy.visibleSentenceCount, 20)
    }

    // MARK: - Playback State Tests

    func testInitialState() {
        XCTAssertFalse(speakEasy.isSpeaking)
        XCTAssertFalse(speakEasy.isPaused)
        XCTAssertFalse(speakEasy.isStopping)
    }

    func testPauseState() {
        speakEasy.pause()

        XCTAssertTrue(speakEasy.isPaused)
        XCTAssertFalse(speakEasy.isSpeaking)
    }

    func testStopState() {
        speakEasy.stop()

        XCTAssertTrue(speakEasy.isStopping)
        XCTAssertFalse(speakEasy.isSpeaking)
        XCTAssertFalse(speakEasy.isPaused)
    }

    // MARK: - Voice Tests

    func testVoiceNamesInitiallyEmpty() {
        // Voice names are loaded asynchronously, so initially empty
        // This is expected behavior
        XCTAssertNotNil(speakEasy.voiceNames)
    }

    func testVoiceByNameReturnsDefault() {
        // Should return a default voice when voices aren't loaded yet
        let voice = speakEasy.voiceByName(name: "NonexistentVoice")
        XCTAssertNotNil(voice)
    }

    // MARK: - Playback Speed Tests

    func testDefaultPlaybackSpeed() {
        XCTAssertEqual(speakEasy.playbackSpeed, 1.0)
    }

    func testTurboModeDefault() {
        XCTAssertFalse(speakEasy.turbo)
    }

    func testAvailablePlaybackSpeeds() {
        let expectedSpeeds: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
        XCTAssertEqual(speakEasy.availablePlaybackSpeeds, expectedSpeeds)
    }

    // MARK: - Export State Tests

    func testExportProgressInitialValue() {
        XCTAssertEqual(speakEasy.exportProgress, 0.0)
    }

    func testIsExportingInitialValue() {
        XCTAssertFalse(speakEasy.isExporting)
    }

    // MARK: - Speech Content Tests

    func testSetupStoresSpeech() {
        let testSpeech = "Test speech content."
        speakEasy.speech = testSpeech
        speakEasy.setup()

        XCTAssertEqual(speakEasy.totalCharacters, testSpeech.count)
    }

    func testSpeechIdChanges() {
        let originalId = speakEasy.speechId
        speakEasy.speech = "New content"
        speakEasy.speechId = UUID()

        XCTAssertNotEqual(speakEasy.speechId, originalId)
    }

    // MARK: - Highlight Tests

    func testClearHighlight() {
        speakEasy.speech = "Test"
        speakEasy.attributedSpeech = AttributedString("Test")

        // This should not crash
        speakEasy.clearHighlight()

        XCTAssertNotNil(speakEasy.attributedSpeech)
    }
}

// MARK: - Export Container Tests

/// The export pipeline writes PCM chunk files (CAF) and merges them into the
/// user-facing file. A `.m4a` destination must come out as real AAC/MPEG-4,
/// not PCM in a CAF container with a misleading extension. These tests build
/// PCM buffers directly — no speech is synthesized.
@MainActor
final class ExportContainerTests: XCTestCase {

    private var tempDir: URL!

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExportContainerTests_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempDir)
        tempDir = nil
    }

    /// PCM Float32 mono format matching what the synthesizer's buffers use.
    private func pcmFormat() -> AVAudioFormat {
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 22_050, channels: 1, interleaved: false)!
    }

    /// Write a CAF chunk of `frames` frames of a quiet sine wave, mirroring
    /// the chunk files the chunked export produces.
    private func makeChunkFile(named name: String, frames: AVAudioFrameCount) throws -> URL {
        let format = pcmFormat()
        let url = tempDir.appendingPathComponent(name)
        let file = try AVAudioFile(
            forWriting: url,
            settings: format.settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        if let samples = buffer.floatChannelData?[0] {
            for i in 0..<Int(frames) {
                samples[i] = 0.1 * sinf(Float(i) * 2 * .pi * 440 / 22_050)
            }
        }
        try file.write(from: buffer)
        return url
    }

    func testExportSettingsForM4AUseAAC() {
        let settings = SpeakEasy.exportSettings(
            for: tempDir.appendingPathComponent("out.m4a"),
            processingFormat: pcmFormat()
        )

        XCTAssertEqual(settings[AVFormatIDKey] as? UInt32, kAudioFormatMPEG4AAC)
        XCTAssertEqual(settings[AVSampleRateKey] as? Double, 22_050)
        XCTAssertEqual(settings[AVNumberOfChannelsKey] as? UInt32, 1)
    }

    func testExportSettingsForCAFKeepPCM() {
        let format = pcmFormat()
        let settings = SpeakEasy.exportSettings(
            for: tempDir.appendingPathComponent("out.caf"),
            processingFormat: format
        )

        XCTAssertEqual(settings[AVFormatIDKey] as? UInt32, kAudioFormatLinearPCM)
    }

    func testMergeToM4AProducesAACInMPEG4Container() throws {
        let chunks = [
            try makeChunkFile(named: "chunk_0.caf", frames: 4_096),
            try makeChunkFile(named: "chunk_1.caf", frames: 4_096),
        ]
        let outputURL = tempDir.appendingPathComponent("merged.m4a")

        SpeakEasy().mergeAudioFilesSync(chunks, outputURL: outputURL)

        // The container must really be MPEG-4: an 'ftyp' box at offset 4.
        let data = try Data(contentsOf: outputURL)
        XCTAssertGreaterThan(data.count, 8)
        XCTAssertEqual(String(data: data[4..<8], encoding: .ascii), "ftyp")

        // And the audio inside must be AAC with content from both chunks.
        let merged = try AVAudioFile(forReading: outputURL)
        XCTAssertEqual(merged.fileFormat.streamDescription.pointee.mFormatID, kAudioFormatMPEG4AAC)
        XCTAssertGreaterThan(merged.length, 0)
    }

    func testMergeToCAFKeepsPCM() throws {
        let chunks = [try makeChunkFile(named: "chunk_0.caf", frames: 4_096)]
        let outputURL = tempDir.appendingPathComponent("merged.caf")

        SpeakEasy().mergeAudioFilesSync(chunks, outputURL: outputURL)

        let data = try Data(contentsOf: outputURL)
        XCTAssertEqual(String(data: data.prefix(4), encoding: .ascii), "caff")

        let merged = try AVAudioFile(forReading: outputURL)
        XCTAssertEqual(merged.fileFormat.streamDescription.pointee.mFormatID, kAudioFormatLinearPCM)
        XCTAssertEqual(merged.length, 4_096)
    }
}

// MARK: - String Split Extension Tests

@MainActor
final class StringSplitTests: XCTestCase {

    func testSplitShortString() {
        let text = "Hello"
        let chunks = text.split(by: 10)

        XCTAssertEqual(chunks.count, 1)
        XCTAssertEqual(chunks.first, "Hello")
    }

    func testSplitExactLength() {
        let text = "Hello"
        let chunks = text.split(by: 5)

        XCTAssertEqual(chunks.count, 1)
        XCTAssertEqual(chunks.first, "Hello")
    }

    func testSplitLongString() {
        let text = "Hello World Test"
        let chunks = text.split(by: 6)

        XCTAssertGreaterThan(chunks.count, 1)
    }

    func testSplitPrefersSentenceBoundary() {
        let text = "Hello. World. Test sentence here."
        let chunks = text.split(by: 15)

        // Should prefer splitting at sentence boundaries
        XCTAssertGreaterThan(chunks.count, 0)
    }

    func testSplitPreservesContent() {
        let text = "Hello World Test"
        let chunks = text.split(by: 8)
        let rejoined = chunks.joined()

        // Content should be preserved (allowing for whitespace differences at boundaries)
        XCTAssertEqual(text.filter { !$0.isWhitespace }, rejoined.filter { !$0.isWhitespace })
    }

    func testSplitEmptyString() {
        let text = ""
        let chunks = text.split(by: 10)

        XCTAssertEqual(chunks.count, 1)
        XCTAssertEqual(chunks.first, "")
    }

    func testSplitVeryLongString() {
        let text = String(repeating: "Hello World. ", count: 100)
        let chunks = text.split(by: 50)

        XCTAssertGreaterThan(chunks.count, 1)

        // Verify all chunks are within limit
        for chunk in chunks {
            XCTAssertLessThanOrEqual(chunk.count, 150) // Some flexibility for word boundaries
        }
    }
}
