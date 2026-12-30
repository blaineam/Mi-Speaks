//
//  RenderAheadBuffer.swift
//  Mi Speaks
//
//  Keeps a run of upcoming sentences rendered to disk, ahead of the playhead.
//
//  For `AVSpeechSynthesizer` this is an optimisation. For any neural engine it
//  is the only workable design: the Kokoro spike established that Metal work
//  from a backgrounded iOS app is killed outright, that `UIBackgroundModes`
//  grants no exemption, and that the CoreML/ANE alternative is unusable for
//  long-form reading (62-phoneme input cap). So a neural voice can only be
//  produced while the app is foreground, and the only way to keep speaking
//  after the screen locks is to have already written the audio down.
//
//  Measured on an iPhone 17 Pro Max, Kokoro renders at roughly RTF 0.33 — about
//  three seconds of speech per second of compute — so a buffer fills far faster
//  than it drains while the user is looking at the app.
//
//  Two constraints from that spike are encoded here:
//    - rendering STOPS the moment the engine says it may not run, because a
//      render that continues into the background does not fail politely, it
//      takes the process with it;
//    - clips are evicted behind the playhead, because MLX peaks around 1.4 GB
//      per render and the device budget has no room for a careless cache.
//

import Foundation

/// Where render work runs. Injectable so tests can drive the buffer
/// deterministically instead of waiting on a queue.
protocol RenderScheduler {
    func schedule(_ work: @escaping @Sendable () -> Void)
}

struct BackgroundRenderScheduler: RenderScheduler {
    private let queue = DispatchQueue(label: "com.blaineam.MiSpeaks.render", qos: .utility)
    func schedule(_ work: @escaping @Sendable () -> Void) { queue.async(execute: work) }
}

/// Runs work inline. Tests only — never ship playback on this.
struct ImmediateRenderScheduler: RenderScheduler {
    func schedule(_ work: @escaping @Sendable () -> Void) { work() }
}

/// Holds work until `drain()` is called. Tests only, and the only way to
/// express "this render is in flight but has not finished" — which is a
/// different state from "this render failed" and the player must treat it
/// differently.
final class ManualRenderScheduler: RenderScheduler {
    private var pending: [() -> Void] = []
    private let lock = NSLock()

    var pendingCount: Int {
        lock.lock(); defer { lock.unlock() }
        return pending.count
    }

    func schedule(_ work: @escaping @Sendable () -> Void) {
        lock.lock(); pending.append(work); lock.unlock()
    }

    /// Run everything queued so far, including work those items queue in turn.
    func drain() {
        while true {
            lock.lock()
            let next = pending.isEmpty ? nil : pending.removeFirst()
            lock.unlock()
            guard let next else { return }
            next()
        }
    }

    /// Run exactly one queued item, for stepping through a fill.
    func step() {
        lock.lock()
        let next = pending.isEmpty ? nil : pending.removeFirst()
        lock.unlock()
        next?()
    }
}

/// Thread-safe by construction: every mutable field below is taken under
/// `lock`, because the buffer is driven from the player on the main thread and
/// from the render queue at the same time. `onClipReady` is wired once at setup.
final class RenderAheadBuffer: @unchecked Sendable {

    struct Configuration {
        /// How far ahead of the playhead to stay rendered. Two minutes covers
        /// a glance away from the screen; a full offline "prepare" is a
        /// separate, user-initiated job rather than a bigger number here.
        var lookaheadSeconds: TimeInterval = 120
        /// Ceiling on sentences rendered ahead, so a document of very short
        /// sentences cannot run away.
        var maxClipsAhead: Int = 60
        /// Clips kept behind the playhead so a small rewind is instant.
        var retainBehind: Int = 2
    }

    struct Request: Equatable {
        let speechID: UUID
        let sentences: [String]
        let voice: String
        let rate: Float
        /// Key into `PreparedAudioStore` when this document has been prepared
        /// for offline. A hit costs a file check instead of a render, which is
        /// the entire point of preparing.
        var preparedKey: String?

        init(
            speechID: UUID,
            sentences: [String],
            voice: String,
            rate: Float,
            preparedKey: String? = nil
        ) {
            self.speechID = speechID
            self.sentences = sentences
            self.voice = voice
            self.rate = rate
            self.preparedKey = preparedKey
        }
    }

    private let engine: SpeechEngine
    private let scheduler: RenderScheduler
    private let directory: URL
    private let configuration: Configuration

    private let lock = NSLock()
    private var request: Request?
    private var clips: [Int: RenderedClip] = [:]
    private var failed: Set<Int> = []
    private var playhead = 0
    private var working = false
    private var generation = 0

    /// Fired on the scheduler's thread whenever a clip becomes available.
    nonisolated(unsafe) var onClipReady: ((RenderedClip) -> Void)?
    /// Fired when a render is refused and the engine now says it may not run,
    /// so a player that is waiting learns that nothing is coming.
    nonisolated(unsafe) var onRenderingHalted: (() -> Void)?

    init(
        engine: SpeechEngine,
        directory: URL,
        configuration: Configuration = Configuration(),
        scheduler: RenderScheduler = BackgroundRenderScheduler()
    ) {
        self.engine = engine
        self.directory = directory
        self.configuration = configuration
        self.scheduler = scheduler
    }

    // MARK: - Control

    /// Point the buffer at a document and start filling from `startingAt`.
    /// Any previous work is abandoned and its clips discarded.
    func begin(_ request: Request, startingAt index: Int = 0) {
        lock.lock()
        generation += 1
        self.request = request
        playhead = max(0, index)
        clips.removeAll()
        failed.removeAll()
        lock.unlock()

        engine.cancelRendering()
        purgeDirectory()
        pump()
    }

    /// Move the playhead, evict what is safely behind it, and top the buffer up.
    func advance(to index: Int) {
        lock.lock()
        playhead = index
        let cutoff = index - configuration.retainBehind
        let stale = clips.keys.filter { $0 < cutoff }
        for key in stale {
            if let clip = clips.removeValue(forKey: key) { discard(clip.url) }
        }
        lock.unlock()
        pump()
    }

    /// Rendering became illegal (the app left the foreground) or possible again.
    func engineAvailabilityChanged() {
        if engine.canRenderNow {
            pump()
        } else {
            engine.cancelRendering()
        }
    }

    func stop() {
        lock.lock()
        generation += 1
        request = nil
        clips.removeAll()
        failed.removeAll()
        lock.unlock()
        engine.cancelRendering()
        purgeDirectory()
    }

    // MARK: - Reading

    /// The clip for `index` if it is already on disk.
    func clip(at index: Int) -> RenderedClip? {
        lock.lock(); defer { lock.unlock() }
        return clips[index]
    }

    /// Seconds of contiguous audio ready from the playhead forward. This is
    /// the number that decides whether it is safe to let the screen lock.
    var bufferedSeconds: TimeInterval {
        lock.lock(); defer { lock.unlock() }
        var total = 0.0
        var index = playhead
        while let clip = clips[index] {
            total += clip.duration
            index += 1
        }
        return total
    }

    var isIdle: Bool {
        lock.lock(); defer { lock.unlock() }
        return !working
    }

    /// Whether the buffer can still produce anything. False means waiting is
    /// pointless — either rendering is not permitted right now (the app left
    /// the foreground) or there is nothing left to render. A player that has
    /// run dry needs to distinguish "hold on" from "this is not coming".
    var canMakeProgress: Bool {
        lock.lock()
        let request = self.request
        let busy = working
        lock.unlock()
        guard let request else { return false }
        // Prepared audio needs no permission, so a prepared document keeps
        // playing in the background where an unprepared one cannot — but only
        // if the passage that's wanted IS prepared. This used to answer yes for
        // any document with a preparation at all, so a jump to an unprepared
        // passage in the background waited silently forever instead of
        // reporting that the audio had run out.
        if let key = request.preparedKey {
            lock.lock()
            let wanted = nextIndexToRender(for: request)
            lock.unlock()
            // Nothing missing in the window: the audio is already there.
            guard let wanted else { return true }
            if PreparedAudioStore.hasClip(for: key, text: request.sentences[wanted]) {
                return true
            }
        }
        guard engine.canRenderNow else { return false }
        lock.lock(); defer { lock.unlock() }
        return busy || nextIndexToRender(for: request) != nil
    }

    // MARK: - Work loop

    /// Render the next missing sentence, if one is wanted and allowed.
    private func pump() {
        // Prepared audio first, and BEFORE the permission gate: a prepared
        // clip needs no rendering, so refusing to serve it because rendering
        // is forbidden would defeat the entire point of preparing for offline.
        // Looped rather than recursive — a fully prepared document would
        // otherwise recurse once per sentence in the look-ahead window.
        //
        // NOT gated on `working`. It was, so a render still in flight when the
        // reader jumped — or one that never finishes because the app has left
        // the foreground — stopped already-prepared audio from being served.
        // A lock-screen chapter skip landed on a prepared passage and sat in
        // silence, and with nothing playing iOS suspended the app.
        while true {
            lock.lock()
            guard let request, let next = nextIndexToRender(for: request) else {
                lock.unlock(); break
            }
            // By the unit's TEXT: prepared audio stays valid across edits
            // elsewhere in the document and across changes to how it's split.
            guard let key = request.preparedKey,
                  let prepared = PreparedAudioStore.clip(
                    for: key, text: request.sentences[next], index: next
                  )
            else { lock.unlock(); break }
            clips[next] = prepared
            lock.unlock()
            onClipReady?(prepared)
        }

        lock.lock()
        guard !working, let request else { lock.unlock(); return }
        guard let next = nextIndexToRender(for: request) else { lock.unlock(); return }
        working = true
        let currentGeneration = generation
        lock.unlock()

        guard engine.canRenderNow else {
            lock.lock(); working = false; lock.unlock()
            return
        }

        scheduler.schedule { [weak self] in
            guard let self else { return }
            self.renderOne(index: next, request: request, generation: currentGeneration)
        }
    }

    private func renderOne(index: Int, request: Request, generation currentGeneration: Int) {
        // Prepared clips are taken in `pump()`, before the permission gate,
        // so anything reaching here genuinely has to be rendered.
        var result: RenderedClip?

        // Whether this attempt was abandoned for lack of permission rather
        // than because the sentence itself is bad. The distinction matters:
        // a permission failure is transient and MUST be retried when the app
        // returns to the foreground, whereas marking it failed would poison
        // those sentences for the rest of the session.
        var deniedPermission = false

        // Re-check immediately before submitting: the app can leave the
        // foreground between scheduling and running, and for a GPU engine that
        // window is the difference between a render and a terminated process.
        if engine.canRenderNow {
            let url = directory.appendingPathComponent(
                "\(request.speechID.uuidString)-\(engine.identifier)-\(index).caf"
            )
            do {
                try FileManager.default.createDirectory(
                    at: directory, withIntermediateDirectories: true
                )
                let clip = try engine.render(
                    sentence: request.sentences[index],
                    voice: request.voice,
                    rate: request.rate,
                    to: url
                )
                result = RenderedClip(
                    sentenceIndex: index,
                    url: clip.url,
                    duration: clip.duration,
                    words: clip.words
                )
            } catch let error as SpeechEngineError
                where error == .notPermittedRightNow || error == .cancelled {
                // Both are transient and MUST NOT poison the sentence.
                //
                // A cancellation used to fall into the generic catch below and
                // be remembered as a failure, which `nextIndexToRender` then
                // skipped for the rest of the session: the playhead sat on a
                // sentence that would never be rendered and never retried, so
                // playback went permanently silent. Tapping around a document
                // produces a cancel per seek, so a few taps were enough to
                // poison whatever the reader landed on.
                deniedPermission = true
            } catch {
                result = nil
            }
        } else {
            deniedPermission = true
        }

        lock.lock()
        working = false
        // A seek or a document change while this was rendering makes the
        // result stale; drop it rather than poisoning the new buffer.
        let stale = currentGeneration != generation
        if stale {
            lock.unlock()
            if let result {
                // No longer wanted HERE, but still the right audio for its
                // text: a prepared document keeps it.
                if let key = request.preparedKey, request.sentences.indices.contains(index) {
                    PreparedAudioStore.adopt(result, text: request.sentences[index], index: index, for: key)
                }
                discard(result.url)
            }
            // And then START the new generation's work. The seek that made this
            // stale called `pump()` while this render held `working`, so it
            // scheduled nothing; returning here without pumping left the
            // buffer idle with the new position never requested. On device a
            // tap mid-read stuck the reader until Play was pressed again. The
            // scheduler is asynchronous, so this cannot recurse.
            pump()
            return
        }
        if let result {
            clips[index] = result
        } else if !deniedPermission {
            // Only a genuine failure is remembered. A denial leaves the
            // sentence pending so it is picked up again by
            // `engineAvailabilityChanged()`.
            failed.insert(index)
        }
        lock.unlock()

        // Outside the lock: this copies a file and rewrites a manifest.
        if let result, let key = request.preparedKey, request.sentences.indices.contains(index) {
            PreparedAudioStore.adopt(result, text: request.sentences[index], index: index, for: key)
        }
        if let result { onClipReady?(result) }
        // Do NOT pump after a denial or a cancellation. The sentence is still
        // pending by design, so pumping would immediately pick the same one and
        // recurse until the stack blows. A denial waits for
        // `engineAvailabilityChanged()`; a cancellation is always followed by
        // the `begin()`/`advance()` that caused it, and those pump.
        if !deniedPermission { pump() }
        else if !engine.canRenderNow { onRenderingHalted?() }
    }

    /// The first sentence at or after the playhead that is missing, still
    /// inside the look-ahead window, and has not already failed.
    private func nextIndexToRender(for request: Request) -> Int? {
        var buffered = 0.0
        var count = 0
        var index = playhead
        while index < request.sentences.count,
              count < configuration.maxClipsAhead,
              buffered < configuration.lookaheadSeconds {
            if let clip = clips[index] {
                buffered += clip.duration
            } else if !failed.contains(index) {
                return index
            }
            index += 1
            count += 1
        }
        return nil
    }

    /// Delete a clip file ONLY if this buffer made it.
    ///
    /// Clips served from a preparation point at the preparation's own files.
    /// Eviction behind the playhead used to delete whatever URL a clip had, so
    /// listening to a prepared document deleted its prepared audio passage by
    /// passage: a skip back to a passage already heard found its file gone and
    /// stalled, and a "prepared" document quietly needed preparing again.
    private func discard(_ url: URL) {
        let own = directory.standardizedFileURL.path
        guard url.standardizedFileURL.path.hasPrefix(own + "/") else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Delete every clip on disk now, without touching one rendered later.
    ///
    /// The deletion runs in the background, and rendering for the new document
    /// starts at once. Listing the folder in the background too meant a slow
    /// device could delete the clip it had just rendered, so the old files are
    /// renamed first, here, and only renamed files are deleted. Whatever a
    /// killed app left behind is renamed and deleted by the next purge.
    private func purgeDirectory() {
        let directory = self.directory
        let manager = FileManager.default
        guard let contents = try? manager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        ), !contents.isEmpty else { return }
        let old = contents.compactMap { file -> URL? in
            let aside = directory.appendingPathComponent("old-\(UUID().uuidString)")
            return (try? manager.moveItem(at: file, to: aside)) == nil ? nil : aside
        }
        DispatchQueue.global(qos: .utility).async {
            for file in old { try? FileManager.default.removeItem(at: file) }
        }
    }
}
