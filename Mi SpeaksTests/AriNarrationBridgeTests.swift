//
//  AriNarrationBridgeTests.swift
//  Mi SpeaksTests
//
//  The Ari narration bridge: Ari (and Scripture Alone) leave a job in the
//  shared App Group container and open mispeaks://render?job=<id>. These tests
//  point the bridge at a temporary container and drive it end to end: routing,
//  the premium gate (checked here, never trusted from the caller), the answer
//  file, the system-voice render (with a mocked synthesizer), and that a job id
//  can never steer reads or writes outside Ari/jobs and Ari/out.
//

import AVFoundation
import XCTest
@testable import Mi_Speaks

@MainActor
final class AriNarrationBridgeTests: XCTestCase {

    private var container: URL!
    private var savedPremium: Any?
    private var savedRendererFactory: (() -> TTSRenderer)!

    private var jobs: URL { container.appendingPathComponent("Ari/jobs", isDirectory: true) }
    private var out: URL { container.appendingPathComponent("Ari/out", isDirectory: true) }

    override func setUp() async throws {
        try await super.setUp()
        container = FileManager.default.temporaryDirectory
            .appendingPathComponent("ari-bridge-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: jobs, withIntermediateDirectories: true)
        AriNarrationBridge.containerOverride = container
        savedRendererFactory = AriNarrationBridge.makeSystemRenderer
        savedPremium = EntitlementManager.userDefaults.object(forKey: "hasPremium")
    }

    override func tearDown() async throws {
        AriNarrationBridge.containerOverride = nil
        AriNarrationBridge.makeSystemRenderer = savedRendererFactory
        if let savedPremium {
            EntitlementManager.userDefaults.set(savedPremium, forKey: "hasPremium")
        } else {
            EntitlementManager.userDefaults.removeObject(forKey: "hasPremium")
        }
        try? FileManager.default.removeItem(at: container)
        try await super.tearDown()
    }

    // MARK: Helpers

    private func setPremium(_ value: Bool) {
        EntitlementManager.userDefaults.set(value, forKey: "hasPremium")
    }

    private func writeJob(
        id: String, text: String = "Hello from Ari.", voiceID: String? = nil, rate: Double = 0.5,
        to directory: URL? = nil
    ) throws {
        let job = AriNarrationBridge.Job(
            id: id, text: text, voiceID: voiceID, rate: rate, resultFilename: nil, failure: nil
        )
        let folder = directory ?? jobs
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(job).write(to: folder.appendingPathComponent("\(id).json"))
    }

    private func answer(for id: String) throws -> AriNarrationBridge.Job {
        let data = try Data(contentsOf: jobs.appendingPathComponent("\(id).done.json"))
        return try JSONDecoder().decode(AriNarrationBridge.Job.self, from: data)
    }

    // MARK: Routing

    func testHandleAcceptsOnlyRenderURLsCarryingAJob() throws {
        XCTAssertTrue(AriNarrationBridge.handle(url: try XCTUnwrap(URL(string: "mispeaks://render?job=\(UUID().uuidString)"))))
        XCTAssertTrue(AriNarrationBridge.handle(url: try XCTUnwrap(URL(string: "MISPEAKS://RENDER?job=scripture-alone-1"))),
                      "scheme and host compare case-insensitively")

        XCTAssertFalse(AriNarrationBridge.handle(url: try XCTUnwrap(URL(string: "https://render?job=abc"))),
                       "a foreign scheme is not ours")
        XCTAssertFalse(AriNarrationBridge.handle(url: try XCTUnwrap(URL(string: "mispeaks://open?job=abc"))),
                       "other mispeaks hosts belong to AppRouter")
        XCTAssertFalse(AriNarrationBridge.handle(url: try XCTUnwrap(URL(string: "mispeaks://render"))),
                       "no job, nothing to do")
        XCTAssertFalse(AriNarrationBridge.handle(url: try XCTUnwrap(URL(string: "mispeaks://render?other=abc"))))
    }

    func testHandleRefusesJobIDsThatAreNotPlainNames() throws {
        for hostile in ["../../escape", "..", "a/b", "%2E%2E%2Fescape", ""] {
            let url = try XCTUnwrap(URL(string: "mispeaks://render?job=\(hostile)"))
            XCTAssertFalse(AriNarrationBridge.handle(url: url), "job=\(hostile) must be refused")
        }
    }

    func testJobIDValidationAcceptsTheIdsRealClientsSend() {
        XCTAssertTrue(AriNarrationBridge.isValidJobID(UUID().uuidString))                       // Ari
        XCTAssertTrue(AriNarrationBridge.isValidJobID("scripture-alone-" + UUID().uuidString))  // Scripture Alone
        XCTAssertTrue(AriNarrationBridge.isValidJobID("job_42"))

        XCTAssertFalse(AriNarrationBridge.isValidJobID(""))
        XCTAssertFalse(AriNarrationBridge.isValidJobID(".."))
        XCTAssertFalse(AriNarrationBridge.isValidJobID("../jobs2/x"))
        XCTAssertFalse(AriNarrationBridge.isValidJobID("a b"))
        XCTAssertFalse(AriNarrationBridge.isValidJobID("a\\b"))
        XCTAssertFalse(AriNarrationBridge.isValidJobID("ünïcode"))
        XCTAssertFalse(AriNarrationBridge.isValidJobID(String(repeating: "a", count: 129)))
        XCTAssertTrue(AriNarrationBridge.isValidJobID(String(repeating: "a", count: 128)))
    }

    // MARK: The premium gate

    func testNonSubscriberGetsAnAnswerSayingPremiumIsRequiredAndNoAudio() async throws {
        setPremium(false)
        let id = UUID().uuidString
        try writeJob(id: id)

        await AriNarrationBridge.run(jobID: id)

        let done = try answer(for: id)
        XCTAssertEqual(done.id, id)
        XCTAssertNil(done.resultFilename, "no audio may be promised to a non-subscriber")
        XCTAssertEqual(done.failure, AriNarrationBridge.Failure.premiumRequired.errorDescription)
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.appendingPathComponent("\(id).caf").path))
    }

    // MARK: Bad requests

    func testMissingOrUnparseableJobWritesNoAnswer() async throws {
        setPremium(true)
        let missing = UUID().uuidString
        await AriNarrationBridge.run(jobID: missing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: jobs.appendingPathComponent("\(missing).done.json").path))

        let garbled = UUID().uuidString
        try Data("{ not json".utf8).write(to: jobs.appendingPathComponent("\(garbled).json"))
        await AriNarrationBridge.run(jobID: garbled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: jobs.appendingPathComponent("\(garbled).done.json").path))
    }

    func testAnOverlongJobIsAnsweredWithAFailureAndNeverRendered() async throws {
        setPremium(true)
        let id = UUID().uuidString
        try writeJob(id: id, text: String(repeating: "word ", count: AriNarrationBridge.maxJobTextCharacters / 4))

        await AriNarrationBridge.run(jobID: id)

        let done = try answer(for: id)
        XCTAssertNil(done.resultFilename)
        XCTAssertEqual(done.failure, AriNarrationBridge.Failure.tooLong.errorDescription)
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.appendingPathComponent("\(id).caf").path))
    }

    func testAJobFileOverTheSizeCapIsIgnored() async throws {
        setPremium(true)
        let id = UUID().uuidString
        try Data(repeating: 0x20, count: AriNarrationBridge.maxJobFileBytes + 1)
            .write(to: jobs.appendingPathComponent("\(id).json"))

        await AriNarrationBridge.run(jobID: id)

        XCTAssertFalse(FileManager.default.fileExists(atPath: jobs.appendingPathComponent("\(id).done.json").path))
    }

    func testAHostileVoiceIDInAJobFallsBackToTheSystemVoice() async throws {
        setPremium(true)
        let synthesizer = MockWritingSynthesizer(buffersPerUtterance: 1)
        AriNarrationBridge.makeSystemRenderer = { TTSRenderer(makeSynthesizer: { synthesizer }) }
        let id = UUID().uuidString
        try writeJob(id: id, voiceID: "af_heart,../../../../escape")

        await AriNarrationBridge.run(jobID: id)

        let done = try answer(for: id)
        XCTAssertNil(done.failure, done.failure ?? "")
        XCTAssertEqual(synthesizer.utterances.count, 1, "a voice id outside the catalog must never reach the Studio engine")
    }

    func testTraversalJobIDNeitherReadsNorWritesOutsideTheJobsFolder() async throws {
        setPremium(false)
        // A perfectly valid job sitting one level above Ari/jobs.
        let ari = container.appendingPathComponent("Ari", isDirectory: true)
        try writeJob(id: "escape", to: ari)

        await AriNarrationBridge.run(jobID: "../escape")

        XCTAssertFalse(FileManager.default.fileExists(atPath: ari.appendingPathComponent("escape.done.json").path),
                       "a job id must not reach a request outside Ari/jobs")
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path),
                       "nothing should be rendered for a refused id")
    }

    // MARK: Rendering

    func testSubscriberJobRendersWithTheSystemVoiceWhenNoStudioVoiceIsInstalled() async throws {
        setPremium(true)
        let synthesizer = MockWritingSynthesizer(buffersPerUtterance: 3)
        AriNarrationBridge.makeSystemRenderer = { TTSRenderer(makeSynthesizer: { synthesizer }) }

        let id = UUID().uuidString
        // Ari's rate is half-scale: 0.75 asks for 1.5x.
        try writeJob(id: id, text: "The lighthouse keeper woke early.", rate: 0.75)

        await AriNarrationBridge.run(jobID: id)

        let done = try answer(for: id)
        XCTAssertNil(done.failure, "an entitled request must not fail: \(done.failure ?? "")")
        XCTAssertEqual(done.resultFilename, "Ari/out/\(id).caf")

        let audioURL = container.appendingPathComponent(try XCTUnwrap(done.resultFilename))
        let file = try AVAudioFile(forReading: audioURL)
        XCTAssertEqual(file.length, 3 * 64, "every synthesized frame lands in the answer")

        let utterance = try XCTUnwrap(synthesizer.utterances.first)
        XCTAssertEqual(utterance.speechString, "The lighthouse keeper woke early.")
        XCTAssertEqual(utterance.rate,
                       min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * 1.5),
                       accuracy: 0.0001)
    }

    func testRendererFailureIsReportedInTheAnswer() async throws {
        setPremium(true)
        AriNarrationBridge.makeSystemRenderer = {
            TTSRenderer(makeSynthesizer: { MockWritingSynthesizer(emitAudio: false) })
        }
        let id = UUID().uuidString
        try writeJob(id: id)

        await AriNarrationBridge.run(jobID: id)

        let done = try answer(for: id)
        XCTAssertNil(done.resultFilename)
        XCTAssertEqual(done.failure, TTSRenderError.noAudioProduced.errorDescription)
    }

    // MARK: Voice list

    func testRunPublishesTheInstalledVoiceListForAri() async throws {
        setPremium(false)
        await AriNarrationBridge.run(jobID: UUID().uuidString)

        let url = container.appendingPathComponent("Ari/voices.json")
        let data = try Data(contentsOf: url)
        let list = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        // Only voices actually on disk may be offered by name.
        for entry in list {
            let id = try XCTUnwrap(entry["id"] as? String)
            XCTAssertTrue(StudioVoiceStore.isVoiceInstalled(id), "\(id) published but not installed")
        }
        XCTAssertEqual(list.count, StudioVoice.all.filter { StudioVoiceStore.isVoiceInstalled($0.id) }.count)
    }
}
