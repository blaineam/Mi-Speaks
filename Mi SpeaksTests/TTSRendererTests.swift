//
//  TTSRendererTests.swift
//  Mi SpeaksTests
//
//  Hermetic: the synthesizer is mocked — no real audio is ever synthesized.
//

import AVFoundation
import XCTest
@testable import Mi_Speaks

/// Mock that emits a couple of small PCM buffers followed by the zero-length
/// end-of-utterance buffer, mimicking AVSpeechSynthesizer.write behavior.
final class MockWritingSynthesizer: SpeechSynthesizing {
    var utterances: [AVSpeechUtterance] = []
    var buffersPerUtterance: Int
    var emitAudio: Bool

    init(buffersPerUtterance: Int = 2, emitAudio: Bool = true) {
        self.buffersPerUtterance = buffersPerUtterance
        self.emitAudio = emitAudio
    }

    static func makeBuffer(frames: AVAudioFrameCount = 64) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 22_050, channels: 1, interleaved: false)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        return buffer
    }

    static func makeEndBuffer() -> AVAudioPCMBuffer {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 22_050, channels: 1, interleaved: false)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16)!
        buffer.frameLength = 0
        return buffer
    }

    func writeUtterance(_ utterance: AVSpeechUtterance, bufferCallback: @escaping (AVAudioBuffer) -> Void) {
        utterances.append(utterance)
        if emitAudio {
            for _ in 0..<buffersPerUtterance {
                bufferCallback(Self.makeBuffer())
            }
        }
        bufferCallback(Self.makeEndBuffer())
    }
}

@MainActor
final class TTSRendererTests: XCTestCase {

    var outputURL: URL!

    override func setUp() async throws {
        try await super.setUp()
        outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("tts-test-\(UUID().uuidString).caf")
    }

    override func tearDown() async throws {
        if let outputURL {
            try? FileManager.default.removeItem(at: outputURL)
        }
        outputURL = nil
        try await super.tearDown()
    }

    func testRenderWritesAudioFile() throws {
        let mock = MockWritingSynthesizer()
        let renderer = TTSRenderer(makeSynthesizer: { mock })

        try renderer.render(text: "Hello world.", voice: nil, rate: 1.0, to: outputURL)

        XCTAssertEqual(mock.utterances.count, 1)
        XCTAssertEqual(mock.utterances[0].speechString, "Hello world.")
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.path))
        let file = try AVAudioFile(forReading: outputURL)
        XCTAssertEqual(file.length, 128, "two 64-frame buffers must be written")
    }

    func testRenderChunksLongText() throws {
        let mock = MockWritingSynthesizer()
        let renderer = TTSRenderer(makeSynthesizer: { mock })
        // Two chunks worth of text (chunk size is 5,000).
        let sentence = "This is a test sentence that repeats. "
        let text = String(repeating: sentence, count: 200) // ~7,800 chars

        try renderer.render(text: text, voice: nil, rate: 1.0, to: outputURL)

        XCTAssertEqual(mock.utterances.count, 2, "text beyond the chunk size must be split")
        let total = mock.utterances.map { $0.speechString.count }.reduce(0, +)
        XCTAssertEqual(total, text.trimmingCharacters(in: .whitespacesAndNewlines).count)
    }

    func testRenderAppliesRateToUtterance() throws {
        let mock = MockWritingSynthesizer()
        let renderer = TTSRenderer(makeSynthesizer: { mock })

        try renderer.render(text: "Speedy.", voice: nil, rate: 2.0, to: outputURL)

        let expected = min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * 2.0)
        XCTAssertEqual(mock.utterances[0].rate, expected, accuracy: 0.001)
    }

    func testRenderDefaultRateLeavesUtteranceUntouched() throws {
        let mock = MockWritingSynthesizer()
        let renderer = TTSRenderer(makeSynthesizer: { mock })

        try renderer.render(text: "Normal.", voice: nil, rate: 1.0, to: outputURL)

        XCTAssertEqual(mock.utterances[0].rate, AVSpeechUtteranceDefaultSpeechRate, accuracy: 0.001)
    }

    func testEmptyTextThrows() {
        let renderer = TTSRenderer(makeSynthesizer: { MockWritingSynthesizer() })
        XCTAssertThrowsError(try renderer.render(text: "   \n", voice: nil, rate: 1.0, to: outputURL)) { error in
            XCTAssertEqual(error as? TTSRenderError, .emptyText)
        }
    }

    func testInvalidRateThrows() {
        let renderer = TTSRenderer(makeSynthesizer: { MockWritingSynthesizer() })
        XCTAssertThrowsError(try renderer.render(text: "Hi.", voice: nil, rate: 3.0, to: outputURL)) { error in
            XCTAssertEqual(error as? TTSRenderError, .invalidRate)
        }
        XCTAssertThrowsError(try renderer.render(text: "Hi.", voice: nil, rate: 0.1, to: outputURL)) { error in
            XCTAssertEqual(error as? TTSRenderError, .invalidRate)
        }
    }

    func testNoAudioProducedThrows() {
        let mock = MockWritingSynthesizer(emitAudio: false)
        let renderer = TTSRenderer(makeSynthesizer: { mock })
        XCTAssertThrowsError(try renderer.render(text: "Silent.", voice: nil, rate: 1.0, to: outputURL)) { error in
            XCTAssertEqual(error as? TTSRenderError, .noAudioProduced)
        }
    }

    func testTemporaryOutputURLIsCAF() {
        let url = TTSRenderer.temporaryOutputURL()
        XCTAssertEqual(url.pathExtension, "caf")
    }
}
