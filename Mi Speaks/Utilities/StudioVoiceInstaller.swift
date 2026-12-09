//
//  StudioVoiceInstaller.swift
//  Mi Speaks
//
//  Fetches the Studio Voices model and voice packs.
//
//  The model is ~310 MB — a download the user consents to, not something to
//  slip into a launch. It uses `URLSessionDownloadTask` rather than streaming
//  bytes by hand: `URLSession.bytes` yields ONE BYTE at a time, and iterating
//  310 million of those in Swift costs minutes of CPU for no reason. A
//  download task also gives correct progress, and `resumeData` so an
//  interrupted download continues instead of starting over — losing 250 MB to
//  a lock screen would be indefensible.
//
//  All 28 voice packs are fetched as part of the install. They are ~510 KB
//  each — 14 MB for the set, against a 310 MB model — and fetching them
//  individually made the mental model worse than the saving was worth:
//  "I downloaded the voices, why is this one still downloading?"
//

import CryptoKit
import Foundation

@MainActor
final class StudioVoiceInstaller: ObservableObject {

    enum Phase: Equatable {
        case notInstalled
        case downloading(completed: Int64, total: Int64)
        case verifying
        case installed
        case failed(String)

        var fraction: Double {
            switch self {
            case .installed: return 1
            case let .downloading(completed, total) where total > 0:
                return min(1, Double(completed) / Double(total))
            default: return 0
            }
        }
    }

    /// Where the weights come from, tried in order.
    ///
    /// **This list is a ship blocker until the first entry is ours.** The
    /// HuggingFace repo is one individual's account with a few hundred
    /// downloads; if it is renamed or deleted, every new install loses the
    /// ability to get voices. The weights are Apache-2.0, so redistribution is
    /// permitted with attribution — see `docs/studio-voices-launch.md`.
    /// Owned by `StudioVoiceSource` so the asset-pack path and the URL path share
    /// one list.
    nonisolated static var baseURLs: [String] { StudioVoiceSource.mirrors }

    /// SHA-256 of the files that must be exactly right.
    ///
    /// The model is verified because a corrupted or altered safetensors fails
    /// deep inside MLX with something unhelpful, and because a download from a
    /// third party should not be trusted on filename alone. Voice packs are
    /// pinned too (`voiceHashes`).
    nonisolated static let expectedHashes: [String: String] = [
        "kokoro-v1_0.safetensors":
            "e910a0d08651e767910c0ba46cee19f40fc28ce1a774c6f2c4c626fe156c87a6",
        "config.json":
            "5abb01e2403b072bf03d04fde160443e209d7a0dad49a423be15196b9b43c17f",
    ].merging(voiceHashes) { first, _ in first }

    /// SHA-256 of every Studio voice pack (`<id>.npy`), taken from the verified
    /// cold copy ("Mi Speaks Voice Model") whose weights and config match the
    /// pins above. A voice pack is parsed as an array, so an altered one is
    /// untrusted input to the parser, not merely a wrong-sounding voice.
    nonisolated static let voiceHashes: [String: String] = [
        "af_alloy.npy":
            "445ae1abcc61bc598e8d5e77cece67d05f905b10c194972acd22a4fbf0e43468",
        "af_aoede.npy":
            "3b7fbd4d3370e6c230bbc255465e5160c58a3765db3d0ceeb79f4c1a657c78ed",
        "af_bella.npy":
            "adf92f9d074ce202966ac1aecd25c5f0eb9e8395d8d3ccb519f77ab321c98952",
        "af_heart.npy":
            "0212418aafafb1e9878f3300787937aa401ac937cff8c0310ffa32963d96c77b",
        "af_jessica.npy":
            "3d32685d7707c120944446f67642d28af08703bfed674ff179e11f04f7e0dae6",
        "af_kore.npy":
            "d8b0604fa03e79d6121d93c5e02e05021e20386b8656f95b5d205d6fa1af5be8",
        "af_nicole.npy":
            "d0c96b799c867a9c03a210f5385353097b0f6ef12f7ab3d777d3227853b129c4",
        "af_nova.npy":
            "a7ec888221fe372f28324d4926d81cff169682bd458c927a42ea725be234dd21",
        "af_river.npy":
            "06479b9964156be429103999a3b6f413eebfd469d167ab087456a1935641fc4c",
        "af_sarah.npy":
            "04c3eff66b437ea6a91f9d8ab170660c67057834553b8a2177bc6ec025ce6025",
        "af_sky.npy":
            "f0ad8d667e3083ace595b46430a99b2204b33d52175558eb057519ae416f2d18",
        "am_adam.npy":
            "836a3c058f9397161580bd8c1925fba35c826e8da718da4b82b9fcdeec8ae5a1",
        "am_echo.npy":
            "29ef1f5a8b486e238d110df57bcc08b43ddbc9a8aa803e30ecb89d03861e9713",
        "am_eric.npy":
            "6498bf201f0fec7c70ed43faece15040618f2c675cb9a1c780cbcc0acfa4ce07",
        "am_fenrir.npy":
            "6940b7633234b3bba450d2adc08b2431ce6f7b4b51ad60f588ba197907a005b9",
        "am_liam.npy":
            "29e7499291d45e522ee52cbbb1fa8924f846d7433b2abe2e256c85d920bd8e04",
        "am_michael.npy":
            "bbb62b3eae08e060f2fcf972d5434144add02bc5f2cc592403f90cab40ae1f4f",
        "am_onyx.npy":
            "3f58ca8d3ef6b4b856bf0016b9cef76db459421d91aa0ef7ee436f92569e165e",
        "am_puck.npy":
            "836a9be38c297f8cae74c32dcfe142c88b5decbce448949db75494cb002a1628",
        "am_santa.npy":
            "3368b44c6760799bc767cc8653fbde824fa0dfa829c43f4c0ec8b8bad0569de0",
        "bf_alice.npy":
            "be8e6bde8f2ccce00b8da8615a63ab53480abf4cd3ffc023f33f3a05d2c23755",
        "bf_emma.npy":
            "806fe5ac92bfd3b393d063e935b0af4b5f45e08c638765725bb60f8097f0f910",
        "bf_isabella.npy":
            "c8fb97c6bb59c159e6bdb3f10df100b0b14cf34205ef478882f6afa554d51caf",
        "bf_lily.npy":
            "6a7096cc0c97719e98268e21b09590a114f94730e756d2426b068533faa696e2",
        "bm_daniel.npy":
            "e0a4dabcc539c02c68198605fb71fa97a73c574c7813e61cf64e47ec1ba5dd15",
        "bm_fable.npy":
            "343e09d7c16f71ea05ab2595c68b9027f49246383b311c455a35f56223e61c7a",
        "bm_george.npy":
            "7692b2123ac5c99ffdcb5dfe8ea6e8f3bad7f2ae040ae3bddfc443241b5c5c21",
        "bm_lewis.npy":
            "1d8385549ec987e3e353f639393f6fc18d288c1cd644d49b6bc5990ecfeef6f0",
    ]

    @Published private(set) var phase: Phase = .notInstalled
    @Published private(set) var installedVoices: Set<String> = []
    /// The single voice pack being fetched right now, if any. The picker used
    /// to show a spinner on every voice it did not have, which means 26
    /// spinners that spin for ever after a partial install — nothing was
    /// downloading them. A spinner has to name something actually in progress.
    @Published private(set) var downloadingVoice: String?

    private var downloader: FileDownloader?
    private var task: Task<Void, Never>?

    init() { refresh() }

    func refresh() {
        phase = StudioVoiceStore.isModelInstalled ? .installed : .notInstalled
        installedVoices = Set(
            StudioVoice.all.map(\.id).filter { StudioVoiceStore.isVoiceInstalled($0) }
        )
    }

    var isBusy: Bool {
        switch phase {
        case .downloading, .verifying: return true
        default: return false
        }
    }

    // MARK: - Install

    /// Download the model and every voice. Once this finishes, every voice in
    /// the picker works — there is no second download waiting behind a tap.
    func install(voice: String = StudioVoice.default) {
        guard !isBusy else { return }
        phase = .downloading(completed: 0, total: 0)
        task = Task { [weak self] in
            guard let self else { return }
            do {
                try StudioVoiceStore.prepareDirectories()

                // Apple-hosted asset pack first: no bandwidth cost, and
                // nothing a third party can take down.
                if try await self.installFromAssetPack() {
                    self.phase = .verifying
                    guard StudioVoiceStore.isModelInstalled else {
                        throw SpeechEngineError.renderFailed(
                            String(localized: "The bundled voice model is incomplete.")
                        )
                    }
                    self.refresh()
                    return
                }

                try await self.fetch("config.json", to: StudioVoiceStore.configURL)
                try await self.fetch(
                    "kokoro-v1_0.safetensors", to: StudioVoiceStore.weightsURL
                )
                // The chosen voice first, so playback can start the moment the
                // rest are still arriving, then everything else.
                try await self.fetchVoice(voice)
                for candidate in StudioVoice.all.map(\.id) where candidate != voice {
                    try Task.checkCancellation()
                    try await self.fetchVoice(candidate)
                }
                self.phase = .verifying
                guard StudioVoiceStore.isModelInstalled else {
                    throw SpeechEngineError.renderFailed(
                        String(localized: "The download finished but the voice model is incomplete.")
                    )
                }
                self.refresh()
            } catch is CancellationError {
                self.refresh()
            } catch {
                self.phase = .failed(Self.describe(error))
            }
        }
    }

    /// Fetch one voice pack (or both halves of a blend).
    /// Fetch one pack and wait for it. `installVoicePack` is the fire-and-forget
    /// form for a button that only needs to start something; a caller that must
    /// act once the voice is actually there — select it, preview it — needs to
    /// await the result rather than poll `installedVoices`.
    func fetchAndRefresh(_ id: String) async {
        guard !isBusy, downloadingVoice == nil else { return }
        downloadingVoice = id
        defer { downloadingVoice = nil }
        do {
            try await fetchVoice(id)
            refresh()
        } catch is CancellationError {
            refresh()
        } catch {
            phase = .failed(Self.describe(error))
        }
    }

    /// Every voice the catalog offers that this device does not have. The
    /// install downloads all 28 up front, but an interrupted one leaves a
    /// partial set behind and nothing ever went back for the rest — a device
    /// was found with 7 of 28, which presents to the user as most of the voices
    /// having no sound.
    var missingVoices: [String] {
        StudioVoice.all.map(\.id).filter { !installedVoices.contains($0) }
    }

    /// Fetch everything still missing, one at a time so a failure stops at the
    /// first bad pack rather than leaving a scatter of half-written files.
    func installMissingVoices() {
        guard !isBusy, downloadingVoice == nil else { return }
        task = Task { [weak self] in
            guard let self else { return }
            for id in self.missingVoices {
                if Task.isCancelled { break }
                self.downloadingVoice = id
                do {
                    try await self.fetchVoice(id)
                } catch is CancellationError {
                    break
                } catch {
                    self.phase = .failed(Self.describe(error))
                    break
                }
                self.refresh()
            }
            self.downloadingVoice = nil
            self.refresh()
        }
    }

    func installVoicePack(_ id: String) {
        guard !isBusy, downloadingVoice == nil else { return }
        downloadingVoice = id
        task = Task { [weak self] in
            guard let self else { return }
            defer { self.downloadingVoice = nil }
            do {
                try await self.fetchVoice(id)
                self.refresh()
            } catch is CancellationError {
                self.refresh()
            } catch {
                self.phase = .failed(Self.describe(error))
            }
        }
    }

    /// Fetch a single voice pack, awaited rather than fire-and-forget.
    /// `installVoicePack` wraps this for the UI; callers that need to know it
    /// finished — the website-sample renderer, which cannot substitute a
    /// different voice — await this directly.
    func fetchVoice(_ id: String) async throws {
        for component in id.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            guard StudioVoice.voice(id: component) != nil,
                  !StudioVoiceStore.isVoiceInstalled(component)
            else { continue }
            try StudioVoiceStore.prepareDirectories()
            try await fetch(
                "voices/\(component).npy", to: StudioVoiceStore.voiceURL(for: component)
            )
        }
    }

    func cancel() {
        downloader?.cancel()
        task?.cancel()
        task = nil
        refresh()
    }

    /// Delete everything. Offered in settings, because 310 MB is worth
    /// reclaiming without deleting the whole app.
    func removeAll() {
        cancel()
        try? StudioVoiceStore.removeAll()
        refresh()
    }

    /// Copy the model and every voice out of the on-demand asset pack.
    ///
    /// Copied rather than read in place because Background Assets never
    /// exposes a path — only `Data` or a file descriptor — and MLX needs a
    /// path. Copying also means a 310 MB model the user deliberately installed
    /// survives the pack being released.
    ///
    /// Returns false when there is no such pack for this app: a build that
    /// predates the upload, or one whose pack is still processing. That is a
    /// reason to try the mirror, not an error to show anyone.
    private func installFromAssetPack() async throws -> Bool {
        do {
            try await StudioVoiceSource.fetchAssetPack { [weak self] done, total in
                Task { @MainActor in
                    self?.phase = .downloading(completed: done, total: total)
                }
            }
        } catch {
            return false
        }
        // Released only once every file is safely copied out — NOT in a
        // `defer`. Releasing on the way out of a failure throws away the 325 MB
        // that just came down, so "Try again" would download all of it a second
        // time to reach the same error.
        try StudioVoiceSource.copyFromAssetPack("config.json", to: StudioVoiceStore.configURL)
        try StudioVoiceSource.copyFromAssetPack(
            "kokoro-v1_0.safetensors", to: StudioVoiceStore.weightsURL
        )
        try Self.verify(StudioVoiceStore.weightsURL, named: "kokoro-v1_0.safetensors")
        try Self.verify(StudioVoiceStore.configURL, named: "config.json")
        for voice in StudioVoice.all.map(\.id) {
            // A copy that fails part-way leaves a short file that would still
            // count as installed, and a voice pack is parsed as an array, so
            // each one is checked against its pin and removed on any failure.
            // One bad voice does not fail the install; it stays "missing" and
            // `installMissingVoices` fetches it from the mirror.
            do {
                try StudioVoiceSource.copyFromAssetPack(
                    "\(voice).npy", to: StudioVoiceStore.voiceURL(for: voice)
                )
                try Self.verify(StudioVoiceStore.voiceURL(for: voice), named: "\(voice).npy")
            } catch {
                try? FileManager.default.removeItem(at: StudioVoiceStore.voiceURL(for: voice))
            }
        }
        await StudioVoiceSource.releaseAssetPack()
        return true
    }

    private func fetch(_ remote: String, to destination: URL) async throws {
        var lastError: Error?
        for base in Self.baseURLs {
            guard let url = URL(string: "\(base)/\(remote)") else { continue }
            do {
                let downloader = FileDownloader()
                self.downloader = downloader
                defer { self.downloader = nil }
                try await downloader.download(from: url, to: destination) { [weak self] completed, total in
                    Task { @MainActor in
                        self?.phase = .downloading(completed: completed, total: total)
                    }
                }
                try Self.verify(destination, named: remote)
                return
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Try the next mirror rather than failing the whole install on
                // one unreachable host.
                lastError = error
                try? FileManager.default.removeItem(at: destination)
            }
        }
        throw lastError ?? SpeechEngineError.renderFailed("Could not download \(remote)")
    }

    /// Check a downloaded file against its expected digest, deleting it on a
    /// mismatch so a bad file is never left behind looking installed.
    nonisolated static func verify(_ url: URL, named remote: String) throws {
        let key = (remote as NSString).lastPathComponent
        guard let expected = expectedHashes[key] else { return }
        let actual = try sha256(of: url)
        guard actual == expected else {
            try? FileManager.default.removeItem(at: url)
            throw SpeechEngineError.renderFailed(
                String(localized: "The downloaded voice model did not match its checksum. Please try again.")
            )
        }
    }

    /// Streamed, because the model is 310 MB and reading it into memory to
    /// hash it would be its own bug.
    nonisolated static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func describe(_ error: Error) -> String {
        if let engineError = error as? SpeechEngineError,
           case let .renderFailed(message) = engineError {
            return message
        }
        return (error as NSError).localizedDescription
    }

    nonisolated static var approximateDownloadDescription: String {
        // 310 MB model + 28 voice packs at ~510 KB.
        String(localized: "About 325 MB")
    }

    nonisolated static func formatted(bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}

/// One URL to one file, with progress and resume.
///
/// Wraps `URLSessionDownloadTask` because it is the only API that both reports
/// byte progress and hands back `resumeData` on cancellation.
private final class FileDownloader: NSObject, URLSessionDownloadDelegate {

    // All five are touched only from URLSession's serial delegate queue.
    nonisolated(unsafe) private var session: URLSession?
    nonisolated(unsafe) private var downloadTask: URLSessionDownloadTask?
    nonisolated(unsafe) private var continuation: CheckedContinuation<URL, Error>?
    nonisolated(unsafe) private var onProgress: ((Int64, Int64) -> Void)?
    nonisolated(unsafe) private var resumeData: Data?
    private let lock = NSLock()

    func download(
        from url: URL,
        to destination: URL,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws {
        self.onProgress = onProgress
        let configuration = URLSessionConfiguration.default
        configuration.allowsCellularAccess = true
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        self.session = session

        let temporary: URL = try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            self.continuation = continuation
            lock.unlock()
            // Resume where a previous attempt stopped, when the server and
            // the saved token still agree; otherwise start clean.
            let task = resumeData.map { session.downloadTask(withResumeData: $0) }
                ?? session.downloadTask(with: url)
            downloadTask = task
            task.resume()
        }

        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temporary, to: destination)
        session.finishTasksAndInvalidate()
    }

    func cancel() {
        downloadTask?.cancel { [weak self] data in
            self?.resumeData = data
        }
    }

    private func settle(_ result: Result<URL, Error>) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        switch result {
        case let .success(url): pending?.resume(returning: url)
        case let .failure(error): pending?.resume(throwing: error)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        onProgress?(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        // The temporary file is deleted as soon as this returns, so it has to
        // be moved somewhere durable synchronously rather than handed off.
        let staged = FileManager.default.temporaryDirectory
            .appendingPathComponent("studio-\(UUID().uuidString)")
        do {
            try FileManager.default.moveItem(at: location, to: staged)
            settle(.success(staged))
        } catch {
            settle(.failure(error))
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let error else { return }   // success already settled above
        if (error as NSError).code == NSURLErrorCancelled {
            settle(.failure(CancellationError()))
        } else {
            settle(.failure(error))
        }
    }
}
