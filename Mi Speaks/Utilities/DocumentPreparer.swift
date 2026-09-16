//
//  DocumentPreparer.swift
//  Mi Speaks
//
//  "Prepare for offline": render a whole document now so it plays later.
//
//  Rendering is only legal while the app is foreground, so a locked-screen
//  listen can only use audio that already exists. The render-ahead buffer
//  keeps a window; this fills the whole thing and keeps it, which is what
//  makes a commute or a flight work.
//
//  At the measured on-device rate — roughly three seconds of speech per second
//  of compute — an hour of audio costs about twenty minutes of foreground
//  work. That is a "start it and put the phone down" operation, not something
//  to hide behind a spinner, so progress is explicit and cancellable.
//

import Foundation

@MainActor
final class DocumentPreparer: ObservableObject {

    enum Phase: Equatable {
        case idle
        case preparing(done: Int, total: Int)
        case finished(clips: Int)
        case failed(String)
        /// The app left the foreground; rendering cannot continue.
        case paused(done: Int, total: Int)

        var fraction: Double {
            switch self {
            case let .preparing(done, total), let .paused(done, total):
                return total > 0 ? Double(done) / Double(total) : 0
            case .finished: return 1
            default: return 0
            }
        }
    }

    @Published private(set) var phase: Phase = .idle

    private let engine: SpeechEngine
    private var task: Task<Void, Never>?

    init(engine: SpeechEngine = StudioEngine.shared) {
        self.engine = engine
    }

    #if DEBUG
    /// For the test that pins one engine per process.
    var engineForTesting: AnyObject { engine }
    #endif

    var isRunning: Bool {
        if case .preparing = phase { return true }
        return false
    }

    /// How much of this document+voice pairing is already on disk.
    nonisolated static func coverage(
        speechID: UUID, voice: String, text: String, units: [String]
    ) -> (done: Int, total: Int) {
        let key = PreparedAudioStore.key(speechID: speechID, voice: voice, text: text)
        return (PreparedAudioStore.preparedCount(for: key, units: units), units.count)
    }

    /// Bumped whenever the document changes, so a disk check that finishes
    /// after the reader has moved on cannot report on the wrong document.
    private var restoreToken = 0

    /// Show what is already prepared for this document, from disk.
    ///
    /// "Ready" used to exist only in the session that did the preparing: the
    /// phase started idle on every launch, so a fully prepared document —
    /// every clip still on disk — offered "Prepare Full Document" again after
    /// an update, a reinstall or simply a relaunch.
    func restore(speechID: UUID, text: String, voice: String) {
        guard case .idle = phase, StudioVoice.isStudioVoice(voice), !text.isEmpty else { return }
        restoreToken += 1
        let token = restoreToken
        Task.detached(priority: .utility) { [weak self] in
            let units = SentenceParser.parse(text).map(\.text)
            let (done, total) = Self.coverage(
                speechID: speechID, voice: voice, text: text, units: units
            )
            await MainActor.run {
                guard let self, token == self.restoreToken,
                      case .idle = self.phase, total > 0, done > 0
                else { return }
                self.phase = done >= total
                    ? .finished(clips: done)
                    : .paused(done: done, total: total)
            }
        }
    }

    func prepare(speechID: UUID, text: String, sentences: [String], voice: String) {
        guard !isRunning, !sentences.isEmpty else { return }
        guard StudioVoice.isStudioVoice(voice), StudioEngine.isAvailable else { return }

        let key = PreparedAudioStore.key(speechID: speechID, voice: voice, text: text)
        phase = .preparing(done: 0, total: sentences.count)

        task = Task { [weak self] in
            guard let self else { return }
            do {
                try PreparedAudioStore.prepare(key)
                var manifest = PreparedAudioStore.manifest(for: key)
                    ?? .init(textHash: PreparedAudioStore.hash(text), voice: voice, entries: [])
                manifest.textHash = PreparedAudioStore.hash(text)
                // Drop entries whose audio has gone, so they are rendered again
                // rather than skipped as done.
                manifest.entries.removeAll { entry in
                    guard let text = entry.text else { return false }
                    return !PreparedAudioStore.hasClip(for: key, text: text)
                }
                // Identical units share one clip, so progress counts units,
                // not renders.
                let occurrences = Dictionary(sentences.map { ($0, 1) }, uniquingKeysWith: +)
                var have = Set(manifest.entries.compactMap(\.text))
                var done = occurrences.reduce(0) { $0 + (have.contains($1.key) ? $1.value : 0) }

                for (index, sentence) in sentences.enumerated() {
                    if Task.isCancelled { break }
                    // Resume rather than redo: a preparation interrupted at
                    // sentence 900 of 1000 should not start from zero.
                    if have.contains(sentence) { continue }

                    guard self.engine.canRenderNow else {
                        self.phase = .paused(done: done, total: sentences.count)
                        try? PreparedAudioStore.save(manifest, for: key)
                        return
                    }

                    let url = PreparedAudioStore.clipURL(for: key, text: sentence)
                    let box = EngineBox(self.engine)
                    let clip = try await Task.detached(priority: .utility) {
                        PreparerBox(try box.engine.render(
                            sentence: sentence, voice: voice, rate: 1, to: url
                        ))
                    }.value.value

                    manifest.entries.append(.init(
                        index: index, duration: clip.duration, words: clip.words,
                        text: sentence, file: url.lastPathComponent
                    ))
                    have.insert(sentence)
                    done += occurrences[sentence] ?? 1
                    self.phase = .preparing(done: done, total: sentences.count)
                    // Save as we go: a crash or a kill at sentence 900 should
                    // not lose 900 sentences of work.
                    if done % 10 == 0 {
                        try? PreparedAudioStore.save(manifest, for: key)
                    }
                }

                manifest.entries.sort { $0.index < $1.index }
                try PreparedAudioStore.save(manifest, for: key)
                self.phase = Task.isCancelled
                    ? .paused(done: done, total: sentences.count)
                    : .finished(clips: done)
            } catch {
                self.phase = .failed(StudioVoiceInstaller.describe(error))
            }
        }
    }

    #if DEBUG
    /// Drive the phase directly, so the lifecycle can be tested without
    /// rendering 900 sentences.
    func setPhaseForTesting(_ phase: Phase) { self.phase = phase }
    #endif

    /// Stop.
    ///
    /// Cancelling the Task alone looked like it did nothing: each sentence is
    /// rendered inside a `Task.detached`, which does NOT inherit cancellation,
    /// and the phase never moved — so the row went on saying "Preparing 41 of
    /// 900" while the user pressed Stop again. The phase now changes at once,
    /// and the loop exits at the next sentence boundary.
    ///
    /// Deliberately does NOT call `engine.cancelRendering()`. The engine is
    /// shared with the reader's render-ahead buffer and its cancel flag is
    /// global, so aborting mid-render would kill whichever render is in flight
    /// — quite possibly the reader's, interrupting playback because the user
    /// stopped a background task. Waiting out one sentence is the cheaper harm.
    func cancel() {
        task?.cancel()
        task = nil
        if case let .preparing(done, total) = phase {
            phase = .paused(done: done, total: total)
        }
    }

    /// Forget this document entirely. Preparation belongs to the document it
    /// was started on: switching speeches used to leave the old run going AND
    /// leave its progress on screen, so a finished tick or a "Preparing 40 of
    /// 900" would follow you onto a document it had nothing to do with.
    func reset() {
        task?.cancel()
        task = nil
        restoreToken += 1
        phase = .idle
    }
}

/// Carries a non-Sendable clip back from a detached render.
private struct PreparerBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}
