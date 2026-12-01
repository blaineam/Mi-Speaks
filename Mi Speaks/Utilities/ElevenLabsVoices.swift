//
//  ElevenLabsVoices.swift
//  Mi Speaks
//
//  Reading aloud in an ElevenLabs voice, with the person's own API key.
//
//  Everything else Mi Speaks says is made on the device. This is the one voice
//  that is not, and it costs the listener credits by the character, so three
//  rules shape the file:
//
//    - nothing is sent until the person has agreed to what is sent, saved a
//      key and chosen the voice;
//    - audio is rendered only just ahead of the listener and kept on disk, so
//      a passage is paid for once and a book is never bought unheard;
//    - a failure STOPS rendering. The render-ahead buffer skips a sentence
//      that fails, which for a dead key or an empty account would mean racing
//      silently through the rest of the document.
//

import AVFoundation
import CryptoKit
import ElevenLabsVoice
import Foundation
import Security

/// How a selected ElevenLabs voice is written into the one voice setting,
/// beside system voice names ("Samantha") and Studio ids ("af_heart").
enum CloudVoiceID {
    static let prefix = "elevenlabs:"

    static func tag(for voiceID: String) -> String { prefix + voiceID }
    static func isCloud(_ tag: String) -> Bool { tag.hasPrefix(prefix) }
    static func voiceID(from tag: String) -> String? {
        guard isCloud(tag) else { return nil }
        let id = String(tag.dropFirst(prefix.count))
        return id.isEmpty ? nil : id
    }
}

/// Where the API key lives. Tests supply their own.
protocol APIKeyStoring: Sendable {
    func read() -> String?
    func write(_ key: String) -> Bool
    func delete()
}

/// This device only, and readable once it has been unlocked, because reading
/// carries on with the screen off.
struct KeychainAPIKeyStore: APIKeyStoring {
    var service = "com.blaineam.Mi-Speaks.elevenlabs"
    var account = "api-key"

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    func read() -> String? {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: AnyObject?
        guard SecItemCopyMatching(search as CFDictionary, &found) == errSecSuccess,
              let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func write(_ key: String) -> Bool {
        delete()
        var item = query
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    func delete() { SecItemDelete(query as CFDictionary) }
}

/// The settings, readable from any thread: playback asks on the main thread and
/// the engine asks on the render queue.
final class ElevenLabsAccount: @unchecked Sendable {

    /// ElevenLabs voices are part of Premium, like Studio Voices. The one
    /// switch to change if bringing your own key should be free.
    static let requiresPremium = true

    private static let consentKey = "MiSpeaks.elevenLabs.consent"
    private static let modelKey = "MiSpeaks.elevenLabs.model"
    private static let namesKey = "MiSpeaks.elevenLabs.voiceNames"

    static let shared: ElevenLabsAccount = {
        #if DEBUG
        // UI tests must never see the owner's key.
        if UITestMode.isActive {
            return ElevenLabsAccount(defaults: UITestMode.defaults,
                                     keys: KeychainAPIKeyStore(service: "com.blaineam.Mi-Speaks.elevenlabs.uitest"))
        }
        #endif
        return ElevenLabsAccount(defaults: .standard, keys: KeychainAPIKeyStore())
    }()

    private let defaults: UserDefaults
    private let keys: APIKeyStoring
    private let lock = NSLock()
    private var cachedKey: String?

    init(defaults: UserDefaults, keys: APIKeyStoring) {
        self.defaults = defaults
        self.keys = keys
    }

    var apiKey: String? {
        lock.lock(); defer { lock.unlock() }
        if let cachedKey { return cachedKey }
        let stored = keys.read()
        if let stored, !stored.isEmpty { cachedKey = stored }
        return cachedKey
    }

    var hasKey: Bool { apiKey != nil }

    /// Agreed to, on this device, after being told what is sent.
    var hasConsent: Bool {
        get { defaults.bool(forKey: Self.consentKey) }
        set { defaults.set(newValue, forKey: Self.consentKey) }
    }

    var model: ElevenLabsModel {
        get { defaults.string(forKey: Self.modelKey).flatMap(ElevenLabsModel.init) ?? .flash }
        set { defaults.set(newValue.rawValue, forKey: Self.modelKey) }
    }

    func saveKey(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, keys.write(trimmed) else { return false }
        lock.lock(); cachedKey = trimmed; lock.unlock()
        return true
    }

    /// Removing the key also withdraws the permission: a new key asks again.
    func removeKey() {
        keys.delete()
        lock.lock(); cachedKey = nil; lock.unlock()
        hasConsent = false
        defaults.removeObject(forKey: Self.namesKey)
    }

    func rememberName(_ name: String, for voiceID: String) {
        var names = defaults.dictionary(forKey: Self.namesKey) as? [String: String] ?? [:]
        names[voiceID] = name
        defaults.set(names, forKey: Self.namesKey)
    }

    func name(forTag tag: String) -> String? {
        guard let id = CloudVoiceID.voiceID(from: tag) else { return nil }
        return (defaults.dictionary(forKey: Self.namesKey) as? [String: String])?[id]
    }

    /// Everything but Premium. Cheapest first, so the keychain is only read
    /// once permission has been given.
    var isAllowed: Bool { hasConsent && hasKey }

    func canSpeak(voice tag: String, hasPremium: Bool) -> Bool {
        CloudVoiceID.voiceID(from: tag) != nil
            && (hasPremium || !Self.requiresPremium)
            && isAllowed
    }
}

/// Audio already paid for. A passage is found again by what it says and who
/// says it, so it survives edits elsewhere in the document.
final class ElevenLabsAudioCache: @unchecked Sendable {

    struct Entry {
        let url: URL
        let duration: TimeInterval
        let words: [SpokenWord]
    }

    private struct Sidecar: Codable {
        let duration: TimeInterval
        let words: [SpokenWord]
    }

    static let defaultBudget: Int64 = 1_000_000_000

    static let shared: ElevenLabsAudioCache = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return ElevenLabsAudioCache(directory: base.appendingPathComponent("ElevenLabsAudio", isDirectory: true))
    }()

    private let directory: URL
    private let budget: Int64
    private let lock = NSLock()

    init(directory: URL, budget: Int64 = ElevenLabsAudioCache.defaultBudget) {
        self.directory = directory
        self.budget = budget
    }

    static func key(voiceID: String, model: ElevenLabsModel, text: String) -> String {
        let source = [voiceID, model.rawValue, text].joined(separator: "\u{1F}")
        return SHA256.hash(data: Data(source.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func audioURL(_ key: String) -> URL { directory.appendingPathComponent("\(key).mp3") }
    private func sidecarURL(_ key: String) -> URL { directory.appendingPathComponent("\(key).json") }

    func contains(_ key: String) -> Bool {
        FileManager.default.fileExists(atPath: sidecarURL(key).path)
            && FileManager.default.fileExists(atPath: audioURL(key).path)
    }

    func entry(for key: String) -> Entry? {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: sidecarURL(key)),
              let sidecar = try? JSONDecoder().decode(Sidecar.self, from: data),
              FileManager.default.fileExists(atPath: audioURL(key).path) else { return nil }
        // The date is what pruning goes by, so listening keeps a passage.
        try? FileManager.default.setAttributes([.modificationDate: Date()],
                                               ofItemAtPath: audioURL(key).path)
        return Entry(url: audioURL(key), duration: sidecar.duration, words: sidecar.words)
    }

    func store(audio: Data, duration: TimeInterval, words: [SpokenWord], for key: String) throws -> Entry {
        lock.lock(); defer { lock.unlock() }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        try audio.write(to: audioURL(key), options: .atomic)
        // The sidecar goes last: an entry exists only once both files do.
        try JSONEncoder().encode(Sidecar(duration: duration, words: words))
            .write(to: sidecarURL(key), options: .atomic)
        pruneLocked(keeping: key)
        return Entry(url: audioURL(key), duration: duration, words: words)
    }

    private func files() -> [(url: URL, size: Int64, date: Date)] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let found = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys)) ?? []
        return found.map { url in
            var fresh = url
            fresh.removeAllCachedResourceValues()
            let values = try? fresh.resourceValues(forKeys: Set(keys))
            return (url, Int64(values?.fileSize ?? 0), values?.contentModificationDate ?? .distantPast)
        }
    }

    var totalBytes: Int64 {
        lock.lock(); defer { lock.unlock() }
        return files().reduce(0) { $0 + $1.size }
    }

    /// Drops the passages heard longest ago once over budget.
    private func pruneLocked(keeping newest: String) {
        let all = files()
        var total = all.reduce(0) { $0 + $1.size }
        guard total > budget else { return }
        for file in all.filter({ $0.url.pathExtension == "mp3" }).sorted(by: { $0.date < $1.date }) {
            guard total > budget else { break }
            let key = file.url.deletingPathExtension().lastPathComponent
            guard key != newest else { continue }
            for url in [audioURL(key), sidecarURL(key)] {
                total -= all.first { $0.url.lastPathComponent == url.lastPathComponent }?.size ?? 0
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    func removeAll() {
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.removeItem(at: directory)
    }

    /// Characters of a document that listening would still have to buy.
    func unsavedCharacters(sentences: [String], voiceID: String, model: ElevenLabsModel) -> Int {
        sentences.reduce(0) { total, sentence in
            let text = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            return contains(Self.key(voiceID: voiceID, model: model, text: text)) ? total : total + text.count
        }
    }
}

/// ElevenLabs as a `SpeechEngine`, so playback, highlighting and seeking are
/// the ones Studio Voices already use.
final class ElevenLabsSpeechEngine: SpeechEngine, @unchecked Sendable {

    static let shared = ElevenLabsSpeechEngine()

    let identifier = "elevenlabs"
    /// Played from files, like any engine that cannot speak live.
    let requiresPrerendering = true

    private let account: ElevenLabsAccount
    private let cache: ElevenLabsAudioCache
    private let makeClient: @Sendable (String) -> ElevenLabsClient
    private let retryDelays: [TimeInterval]
    private let measure: @Sendable (Data) -> TimeInterval?

    private let lock = NSLock()
    private var failure: ElevenLabsError?
    private var inFlight: Task<Void, Never>?
    private var cancellations = 0

    init(account: ElevenLabsAccount = .shared,
         cache: ElevenLabsAudioCache = .shared,
         makeClient: @escaping @Sendable (String) -> ElevenLabsClient = { ElevenLabsClient(apiKey: $0) },
         retryDelays: [TimeInterval] = [1, 3],
         measure: @escaping @Sendable (Data) -> TimeInterval? = { try? AVAudioPlayer(data: $0).duration }) {
        self.account = account
        self.cache = cache
        self.makeClient = makeClient
        self.retryDelays = retryDelays
        self.measure = measure
    }

    /// Why rendering stopped, until `clearFailure()`.
    var lastFailure: ElevenLabsError? {
        lock.lock(); defer { lock.unlock() }
        return failure
    }

    /// Pressing Play is a new attempt.
    func clearFailure() {
        lock.lock(); failure = nil; lock.unlock()
    }

    /// False once something has failed: it is what makes the buffer wait
    /// instead of skipping ahead, and the player say so.
    var canRenderNow: Bool { lastFailure == nil && account.isAllowed }

    func cancelRendering() {
        lock.lock()
        cancellations += 1
        let task = inFlight
        lock.unlock()
        task?.cancel()
    }

    /// Blocking, like every engine; the buffer calls it off the main thread.
    /// Speed is the player's job, so one saved clip serves every speed.
    func render(sentence: String, voice: String, rate: Float, to url: URL) throws -> RenderedClip {
        let text = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw SpeechEngineError.emptyText }
        guard let voiceID = CloudVoiceID.voiceID(from: voice), account.isAllowed,
              let apiKey = account.apiKey else { throw SpeechEngineError.notPermittedRightNow }

        let model = account.model
        let key = ElevenLabsAudioCache.key(voiceID: voiceID, model: model, text: text)
        if let saved = cache.entry(for: key) {
            return RenderedClip(sentenceIndex: 0, url: saved.url, duration: saved.duration,
                                words: saved.words)
        }

        let request = ElevenLabsSpeechRequest(text: text, voiceID: voiceID, model: model)
        let speech: ElevenLabsTimedSpeech
        do {
            speech = try fetch(request, client: makeClient(apiKey))
        } catch let error as SpeechEngineError {
            throw error
        } catch {
            let reason = (error as? ElevenLabsError) ?? .network(error.localizedDescription)
            lock.lock(); failure = reason; lock.unlock()
            // "Not now" leaves the sentence waiting; any other error would
            // mark it failed and move on to the next one.
            throw SpeechEngineError.notPermittedRightNow
        }

        guard let duration = measure(speech.audio), duration > 0 else {
            lock.lock(); failure = .invalidResponse; lock.unlock()
            throw SpeechEngineError.notPermittedRightNow
        }
        // `Self.words` ranges refer to the sentence as the reader holds it.
        let words = Self.words(speech.words, in: sentence)
        do {
            let saved = try cache.store(audio: speech.audio, duration: duration, words: words, for: key)
            return RenderedClip(sentenceIndex: 0, url: saved.url, duration: duration, words: words)
        } catch {
            // A full disk must not lose audio that has been paid for.
            let fallback = url.deletingPathExtension().appendingPathExtension("mp3")
            try speech.audio.write(to: fallback, options: .atomic)
            return RenderedClip(sentenceIndex: 0, url: fallback, duration: duration, words: words)
        }
    }

    private final class Outcome: @unchecked Sendable {
        var result: Result<ElevenLabsTimedSpeech, Error> = .failure(CancellationError())
    }

    private func fetch(_ request: ElevenLabsSpeechRequest,
                       client: ElevenLabsClient) throws -> ElevenLabsTimedSpeech {
        lock.lock(); let startedAt = cancellations; lock.unlock()
        var attempt = 0
        while true {
            let done = DispatchSemaphore(value: 0)
            let outcome = Outcome()
            lock.lock()
            guard cancellations == startedAt else {
                lock.unlock()
                throw SpeechEngineError.cancelled
            }
            inFlight = Task.detached {
                do { outcome.result = .success(try await client.timedSpeech(request)) }
                catch { outcome.result = .failure(error) }
                done.signal()
            }
            lock.unlock()
            done.wait()

            lock.lock()
            inFlight = nil
            let cancelled = cancellations != startedAt
            lock.unlock()

            switch outcome.result {
            case .success(let speech):
                // Paid for already, so kept even if no longer wanted.
                return speech
            case .failure(let error):
                if cancelled || error is CancellationError { throw SpeechEngineError.cancelled }
                guard attempt < retryDelays.count, Self.isTransient(error) else { throw error }
                Thread.sleep(forTimeInterval: retryDelays[attempt])
                attempt += 1
            }
        }
    }

    static func isTransient(_ error: Error) -> Bool {
        switch error as? ElevenLabsError {
        case .network, .rateLimited: return true
        case .server(let status, _): return status >= 500
        default: return false
        }
    }

    /// Places each timed word in the sentence, in order, as UTF-16 ranges. A
    /// word that cannot be found is left out rather than highlighted wrongly.
    static func words(_ timed: [ElevenLabsTimedSpeech.Word], in sentence: String) -> [SpokenWord] {
        let text = sentence as NSString
        var from = 0
        return timed.compactMap { word in
            let found = text.range(of: word.text, options: .literal,
                                   range: NSRange(location: from, length: text.length - from))
            guard found.location != NSNotFound else { return nil }
            from = found.location + found.length
            return SpokenWord(range: found, start: word.start, end: word.end)
        }
    }

    static func message(for error: ElevenLabsError) -> String {
        switch error {
        case .missingKey, .invalidKey:
            return String(localized: "ElevenLabs did not accept this API key.")
        case .forbidden:
            return String(localized: "This API key does not have permission for that. It needs access to Text to Speech and to read Voices.")
        case .quotaExceeded:
            return String(localized: "Your ElevenLabs credits, or this key's credit limit, have run out.")
        case .rateLimited:
            return String(localized: "ElevenLabs is receiving too many requests. Try again shortly.")
        case .voiceNotFound:
            return String(localized: "That ElevenLabs voice is no longer available. Choose another.")
        case .textTooLong:
            return String(localized: "That passage is too long for this ElevenLabs model.")
        case .emptyText:
            return String(localized: "There is no text to render.")
        case .invalidResponse:
            return String(localized: "ElevenLabs sent a response that could not be read.")
        case .network(let detail):
            return String(localized: "Could not reach ElevenLabs: \(detail)")
        case .server(let status, _):
            return String(localized: "ElevenLabs returned an error (\(status)).")
        }
    }
}
