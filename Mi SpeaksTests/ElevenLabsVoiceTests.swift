//
//  ElevenLabsVoiceTests.swift
//  Mi SpeaksTests
//
//  The ElevenLabs voice sends text off the device and spends the listener's
//  credits, so what is tested here is mostly what must not happen: sending
//  without permission, paying twice, buying far ahead, and skipping through a
//  document when rendering fails. The network is a stub and the key lives in
//  memory.
//

import AVFoundation
import ElevenLabsVoice
import XCTest
@testable import Mi_Speaks

private final class CloudStubProtocol: URLProtocol {
    struct Reply { let status: Int; let body: Data }
    /// Served in order; the last one repeats.
    nonisolated(unsafe) static var replies: [Reply] = []
    nonisolated(unsafe) static var requestCount = 0
    private static let lock = NSLock()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.lock.lock()
        Self.requestCount += 1
        let reply = Self.replies.count > 1 ? Self.replies.removeFirst() : Self.replies[0]
        Self.lock.unlock()
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status,
                                       httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    static var speech: Reply {
        let audio = Data("mp3".utf8).base64EncodedString()
        return Reply(status: 200, body: Data("""
        {"audio_base64":"\(audio)","alignment":{"characters":["H","i","."],
        "character_start_times_seconds":[0,0.2,0.4],"character_end_times_seconds":[0.2,0.4,0.5]}}
        """.utf8))
    }

    static var outOfCredits: Reply {
        Reply(status: 401, body: Data(#"{"detail":{"status":"quota_exceeded"}}"#.utf8))
    }
}

private final class MemoryKeys: APIKeyStoring, @unchecked Sendable {
    var key: String?
    var reads = 0
    func read() -> String? { reads += 1; return key }
    func write(_ new: String) -> Bool { key = new; return true }
    func delete() { key = nil }
}

private final class SilentOutput: ClipAudioOutput {
    var isPlaying = false
    var currentTime: TimeInterval = 0
    var onFinish: (() -> Void)?
    func play(url: URL, rate: Float, at time: TimeInterval) throws { isPlaying = true }
    func pause() { isPlaying = false }
    func resume() { isPlaying = true }
    func stop() { isPlaying = false }
    func set(rate: Float) {}
}

@MainActor
final class ElevenLabsVoiceTests: XCTestCase {

    private var folder: URL!
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var keys: MemoryKeys!
    private var account: ElevenLabsAccount!
    private var cache: ElevenLabsAudioCache!

    private let tag = CloudVoiceID.tag(for: "voice1")

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ElevenLabsTests-\(UUID().uuidString)", isDirectory: true)
        suiteName = "test.elevenlabs.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        keys = MemoryKeys()
        account = ElevenLabsAccount(defaults: defaults, keys: keys)
        cache = ElevenLabsAudioCache(directory: folder.appendingPathComponent("cache"))
        CloudStubProtocol.replies = [CloudStubProtocol.speech]
        CloudStubProtocol.requestCount = 0
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: folder)
    }

    private func allow() {
        XCTAssertTrue(account.saveKey("test-key"))
        account.hasConsent = true
    }

    private func makeEngine() -> ElevenLabsSpeechEngine {
        ElevenLabsSpeechEngine(
            account: account, cache: cache,
            makeClient: { key in
                let configuration = URLSessionConfiguration.ephemeral
                configuration.protocolClasses = [CloudStubProtocol.self]
                return ElevenLabsClient(apiKey: key, session: URLSession(configuration: configuration))
            },
            retryDelays: [0, 0],
            measure: { _ in 10 })
    }

    private func render(_ engine: ElevenLabsSpeechEngine, _ sentence: String) throws -> RenderedClip {
        try engine.render(sentence: sentence, voice: tag, rate: 1,
                          to: folder.appendingPathComponent("unused.caf"))
    }

    // MARK: Permission

    func testNothingIsSentWithoutPermissionAndAKey() {
        let engine = makeEngine()
        XCTAssertFalse(engine.canRenderNow)
        XCTAssertEqual(keys.reads, 0, "the keychain is not touched before permission")
        XCTAssertThrowsError(try render(engine, "Secret."))
        XCTAssertTrue(account.saveKey("test-key"))
        XCTAssertThrowsError(try render(engine, "Secret."), "a key alone is not permission")
        XCTAssertEqual(CloudStubProtocol.requestCount, 0)
    }

    func testRemovingTheKeyWithdrawsPermission() {
        allow()
        XCTAssertTrue(account.isAllowed)
        account.removeKey()
        XCTAssertNil(keys.key)
        XCTAssertFalse(account.hasConsent)
        XCTAssertFalse(account.isAllowed)
    }

    func testSpeakingNeedsPremiumAnElevenLabsVoiceAndPermission() {
        XCTAssertFalse(account.canSpeak(voice: tag, hasPremium: true))
        allow()
        XCTAssertTrue(account.canSpeak(voice: tag, hasPremium: true))
        XCTAssertEqual(account.canSpeak(voice: tag, hasPremium: false), !ElevenLabsAccount.requiresPremium)
        XCTAssertFalse(account.canSpeak(voice: "Samantha", hasPremium: true))
        XCTAssertFalse(account.canSpeak(voice: CloudVoiceID.prefix, hasPremium: true))
    }

    func testCloudVoicesAreNeverTakenForStudioVoices() {
        XCTAssertFalse(StudioVoice.isStudioVoice(tag))
        XCTAssertEqual(CloudVoiceID.voiceID(from: tag), "voice1")
        XCTAssertNil(CloudVoiceID.voiceID(from: "af_heart"))
    }

    // MARK: Paying once

    func testAPassageIsBoughtOnce() throws {
        allow()
        let engine = makeEngine()
        let first = try render(engine, "Hi.")
        let again = try render(engine, "  Hi.  ")
        XCTAssertEqual(CloudStubProtocol.requestCount, 1)
        XCTAssertEqual(first.url, again.url)
        XCTAssertEqual(again.duration, 10)
        XCTAssertEqual(again.words.map(\.range), [NSRange(location: 0, length: 3)])
    }

    func testChangingModelOrVoiceIsADifferentRecording() {
        let a = ElevenLabsAudioCache.key(voiceID: "a", model: .flash, text: "Hi.")
        XCTAssertNotEqual(a, ElevenLabsAudioCache.key(voiceID: "b", model: .flash, text: "Hi."))
        XCTAssertNotEqual(a, ElevenLabsAudioCache.key(voiceID: "a", model: .v3, text: "Hi."))
    }

    func testUnsavedCharactersCountsOnlyWhatWouldBeBought() throws {
        allow()
        _ = try render(makeEngine(), "Hi.")
        XCTAssertEqual(cache.unsavedCharacters(sentences: ["Hi.", "Later on."],
                                               voiceID: "voice1", model: .flash), 9)
    }

    func testTheCacheDropsTheOldestAudioOverBudget() throws {
        let small = ElevenLabsAudioCache(directory: folder.appendingPathComponent("small"), budget: 2_500)
        let audio = Data(count: 1_000)
        _ = try small.store(audio: audio, duration: 1, words: [], for: "one")
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -3_600)],
            ofItemAtPath: folder.appendingPathComponent("small/one.mp3").path)
        _ = try small.store(audio: audio, duration: 1, words: [], for: "two")
        _ = try small.store(audio: audio, duration: 1, words: [], for: "three")
        XCTAssertFalse(small.contains("one"))
        XCTAssertTrue(small.contains("three"))
        XCTAssertLessThanOrEqual(small.totalBytes, 2_500)
        small.removeAll()
        XCTAssertEqual(small.totalBytes, 0)
    }

    // MARK: Failure

    func testRunningOutStopsRenderingUntilAskedAgain() {
        allow()
        CloudStubProtocol.replies = [CloudStubProtocol.outOfCredits]
        let engine = makeEngine()
        XCTAssertThrowsError(try render(engine, "One.")) {
            XCTAssertEqual($0 as? SpeechEngineError, .notPermittedRightNow,
                           "any other error would make the buffer skip the sentence")
        }
        XCTAssertEqual(engine.lastFailure, .quotaExceeded)
        XCTAssertFalse(engine.canRenderNow)
        XCTAssertEqual(CloudStubProtocol.requestCount, 1, "not worth retrying")
        engine.clearFailure()
        XCTAssertTrue(engine.canRenderNow)
    }

    func testABriefServerErrorIsRetried() throws {
        allow()
        CloudStubProtocol.replies = [.init(status: 503, body: Data()), CloudStubProtocol.speech]
        let engine = makeEngine()
        _ = try render(engine, "Hi.")
        XCTAssertEqual(CloudStubProtocol.requestCount, 2)
        XCTAssertNil(engine.lastFailure)
    }

    func testAFailureDoesNotRaceThroughTheDocument() {
        allow()
        CloudStubProtocol.replies = [CloudStubProtocol.outOfCredits]
        var halted = 0
        let buffer = RenderAheadBuffer(
            engine: makeEngine(), directory: folder.appendingPathComponent("clips"),
            configuration: SpeakEasy.cloudBufferConfiguration, scheduler: ImmediateRenderScheduler())
        buffer.onRenderingHalted = { halted += 1 }
        buffer.begin(.init(speechID: UUID(), sentences: ["One.", "Two.", "Three.", "Four."],
                           voice: tag, rate: 1))
        XCTAssertEqual(CloudStubProtocol.requestCount, 1)
        XCTAssertEqual(halted, 1)
        XCTAssertFalse(buffer.canMakeProgress)
    }

    func testAWaitingPlayerIsToldNothingIsComing() {
        allow()
        CloudStubProtocol.replies = [CloudStubProtocol.outOfCredits]
        let scheduler = ManualRenderScheduler()
        let buffer = RenderAheadBuffer(
            engine: makeEngine(), directory: folder.appendingPathComponent("clips"),
            configuration: SpeakEasy.cloudBufferConfiguration, scheduler: scheduler)
        var stalls = 0
        var callbacks = ClipPlayer.Callbacks()
        callbacks.onStalled = { stalls += 1 }
        let player = ClipPlayer(buffer: buffer, output: SilentOutput(), callbacks: callbacks)
        player.start(speechID: UUID(), sentences: ["One.", "Two."], at: 0, voice: tag, rate: 1)
        XCTAssertEqual(stalls, 0, "still rendering")
        scheduler.drain()
        XCTAssertEqual(stalls, 1)
        XCTAssertEqual(player.sentenceIndex, 0, "the place is kept")
        player.stop()
    }

    func testOnlyAFewSentencesAreBoughtAhead() {
        allow()
        let buffer = RenderAheadBuffer(
            engine: makeEngine(), directory: folder.appendingPathComponent("clips"),
            configuration: SpeakEasy.cloudBufferConfiguration, scheduler: ImmediateRenderScheduler())
        buffer.begin(.init(speechID: UUID(), sentences: (1...50).map { "Sentence \($0)." },
                           voice: tag, rate: 1))
        // Each stubbed clip is 10 seconds and the look-ahead is 20.
        XCTAssertEqual(CloudStubProtocol.requestCount, 2)
        buffer.stop()
    }

    // MARK: Settings that are kept

    func testTheModelAndVoiceNamesAreRemembered() {
        XCTAssertEqual(account.model, .flash)
        account.model = .multilingual
        account.rememberName("Aria", for: "voice1")
        let again = ElevenLabsAccount(defaults: defaults, keys: keys)
        XCTAssertEqual(again.model, .multilingual)
        XCTAssertEqual(again.name(forTag: tag), "Aria")
        XCTAssertNil(again.name(forTag: CloudVoiceID.tag(for: "other")))
        XCTAssertNil(again.name(forTag: "Samantha"))
        XCTAssertFalse(again.saveKey("   "), "an empty key is not saved")
    }

    func testTheKeychainStoreKeepsReplacesAndDeletesAKey() throws {
        // Its own service name, so no real key is ever touched.
        let store = KeychainAPIKeyStore(service: "test.elevenlabs.\(UUID().uuidString)")
        defer { store.delete() }
        XCTAssertNil(store.read())
        try XCTSkipUnless(store.write("first"), "the keychain needs a signed test host")
        XCTAssertTrue(store.write("second"))
        XCTAssertEqual(store.read(), "second")
        store.delete()
        XCTAssertNil(store.read())
    }

    func testEveryFailureHasItsOwnExplanation() {
        let errors: [ElevenLabsError] = [
            .invalidKey, .forbidden, .quotaExceeded, .rateLimited, .voiceNotFound,
            .textTooLong(limit: 5), .emptyText, .invalidResponse, .network("offline"),
            .server(status: 500, message: nil),
        ]
        let messages = errors.map(ElevenLabsSpeechEngine.message(for:))
        XCTAssertEqual(Set(messages).count, errors.count)
        XCTAssertFalse(messages.contains(""))
        XCTAssertEqual(ElevenLabsSpeechEngine.message(for: .missingKey),
                       ElevenLabsSpeechEngine.message(for: .invalidKey))
        XCTAssertTrue(ElevenLabsSpeechEngine.message(for: .network("offline")).contains("offline"))
    }

    func testOnlyPassingTroubleIsRetried() {
        XCTAssertTrue(ElevenLabsSpeechEngine.isTransient(ElevenLabsError.rateLimited))
        XCTAssertTrue(ElevenLabsSpeechEngine.isTransient(ElevenLabsError.network("x")))
        XCTAssertFalse(ElevenLabsSpeechEngine.isTransient(ElevenLabsError.server(status: 400, message: nil)))
        XCTAssertFalse(ElevenLabsSpeechEngine.isTransient(ElevenLabsError.invalidKey))
        XCTAssertFalse(ElevenLabsSpeechEngine.isTransient(CancellationError()))
    }

    func testUnreadableAudioStopsRendering() {
        allow()
        let engine = ElevenLabsSpeechEngine(
            account: account, cache: cache,
            makeClient: { key in
                let configuration = URLSessionConfiguration.ephemeral
                configuration.protocolClasses = [CloudStubProtocol.self]
                return ElevenLabsClient(apiKey: key, session: URLSession(configuration: configuration))
            },
            retryDelays: [], measure: { _ in nil })
        XCTAssertThrowsError(try render(engine, "Hi."))
        XCTAssertEqual(engine.lastFailure, .invalidResponse)
        XCTAssertEqual(cache.totalBytes, 0, "nothing unplayable is saved")
    }

    // MARK: In the reader

    func testExportIsRefusedRatherThanReadInAnotherVoice() {
        let reader = SpeakEasy.shared
        let before = reader.errorDescription
        defer {
            reader.isShowingSpeakingErrorAlert = false
            reader.errorDescription = before
        }
        reader.share(tag, fileURL: folder.appendingPathComponent("out.m4a"))
        XCTAssertTrue(reader.isShowingSpeakingErrorAlert)
        XCTAssertFalse(reader.isExporting)
    }

    func testAVoiceThatIsNotSetUpIsExplained() {
        // The shared account has no permission in a test run, so nothing can be sent.
        XCTAssertFalse(ElevenLabsAccount.shared.hasConsent)
        let reader = SpeakEasy.shared
        let speech = reader.speech
        defer {
            reader.stop()
            reader.cloudVoiceProblem = nil
            reader.isShowingSpeakingErrorAlert = false
            reader.speech = speech
        }
        reader.speech = "A sentence to read."
        reader.setup()
        reader.speak(tag)
        XCTAssertNotNil(reader.cloudVoiceProblem)
        XCTAssertEqual(CloudStubProtocol.requestCount, 0)
    }

    // MARK: Highlighting

    func testWordTimingsBecomeRangesInTheSentence() {
        let sentence = "🎉 the cat, the end."
        let timed: [ElevenLabsTimedSpeech.Word] = ["🎉", "the", "cat,", "missing", "the", "end."]
            .enumerated().map { .init(text: $1, start: Double($0), end: Double($0) + 1) }
        let words = ElevenLabsSpeechEngine.words(timed, in: sentence)
        XCTAssertEqual(words.map { (sentence as NSString).substring(with: $0.range) },
                       ["🎉", "the", "cat,", "the", "end."])
        XCTAssertEqual(words[3].range.location, 12, "the second 'the', not the first again")
    }
}
