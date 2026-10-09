//
//  WatchPlayerModel.swift
//  Mi Speaks Watch
//
//  On-watch TTS playback engine: sentence-chained speech with word-level
//  highlight and progress reporting into the cross-device LWW sync store.
//
//  AUDIO ROUTING (the watch-speaker saga, builds 26→32):
//
//  Build 32 (the fix that finally targets the REAL root cause): each sentence
//  is first SYNTHESIZED TO A TEMP AUDIO FILE with
//  `AVSpeechSynthesizer.write(_:toBufferCallback:)` (the legitimate
//  file-saving use of that API — we append every PCM buffer into an
//  `AVAudioFile` .caf), and then PLAYED with `AVAudioPlayer(contentsOf:)`.
//  `AVAudioPlayer` reading a local file DOES route to the Apple Watch built-in
//  speaker. `AVSpeechSynthesizer.speak()` does NOT.
//
//  WHY EVERY EARLIER BUILD WAS SILENT ON DEVICE:
//  * Builds 26/27 activated the session with the async
//    `activate(options:completionHandler:)` + `.longFormAudio`; on watchOS
//    that long-form path is documented Bluetooth-only (route picker, never the
//    built-in speaker) — so TTS was AirPods-or-silence.
//  * Builds 29/30 used `write(toBufferCallback:)` rendered into an
//    AVAudioEngine/AVAudioPlayerNode — silent on device from a
//    buffer/connection format mismatch
//    (`_outputFormat.channelCount == buffer.format.channelCount` is false).
//  * Build 31 went back to LIVE `AVSpeechSynthesizer.speak()`. This is the
//    DOCUMENTED LIMITATION that doomed it: on Apple Watch Series 4 and later,
//    live `speak()` will not drive the built-in speaker — only Bluetooth, or
//    silence (confirmed on the Apple Developer Forums + Hacking with Swift).
//    No audio-session shape can fix that, because the limitation is in the
//    live-speak path itself, not the session.
//
//  THE WORKING APPROACH (what other watch apps actually use, build 32):
//  synthesize the utterance to a file, then play the file with AVAudioPlayer.
//  `AVSpeechSynthesizer` is kept ONLY for (a) rendering-to-file via
//  `write(_:toBufferCallback:)` and (b) the real-time
//  `willSpeakRangeOfSpeechString` markers that fire DURING the write — those
//  give us each word's character range, which we map to an audio time offset
//  and replay against `AVAudioPlayer.currentTime` to drive the brand-pink
//  word highlight while the FILE plays.
//
//  SESSION: `.playback` / mode `.default` / policy `.default` (NOT
//  `.longFormAudio`), activated synchronously (`setActive(true)`) before
//  playback. The watch Info.plist declares `UIBackgroundModes=[audio]`.
//
//  SELF-DIAGNOSING: after each playback attempt the engine reports the ACTUAL
//  runtime facts (current output route, whether the file rendered + its
//  duration, whether setActive succeeded, AVAudioPlayer.isPlaying, any error)
//  back to the model, which publishes them to an always-on on-screen status
//  line (Release too) so the user can read the route off the watch and report
//  it. The os.Logger lines (subsystem com.blaineam.Mi-Speaks.watch, category
//  tts) are kept alongside.
//
//  Also publishes truthful state to the system Now Playing center (Smart
//  Stack tile) and answers remote commands, via NowPlayingController.
//
//  Also compiled into the iOS app target so its logic is unit-testable with
//  a mocked synthesizer (no real audio in tests).
//

import AVFoundation
import Combine
import Foundation
import MediaPlayer
import os

/// QA/route-diagnostics logger. Unified-logging (not stdout) so the route
/// and word-tick evidence is retrievable from `log show` on device.
private let miSpeaksTTSLog = Logger(subsystem: "com.blaineam.Mi-Speaks.watch", category: "tts")

/// Abstraction over the playback engine so tests can mock it. The contract is
/// transport-shaped (speak / pause / continue / stop) and the implementor
/// fires the standard `AVSpeechSynthesizerDelegate` callbacks back to the
/// model — so the model is agnostic to whether speech is live (mock) or
/// rendered-to-file then played by AVAudioPlayer (real, build 32).
protocol SpeakingSynthesizer: AnyObject {
    var delegate: AVSpeechSynthesizerDelegate? { get set }
    func speak(_ utterance: AVSpeechUtterance)
    @discardableResult func pauseSpeaking(at boundary: AVSpeechBoundary) -> Bool
    @discardableResult func continueSpeaking() -> Bool
    @discardableResult func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool
}

extension AVSpeechSynthesizer: SpeakingSynthesizer {}

// MARK: - Playback diagnostics (self-diagnosing on-screen status)

/// The runtime facts we surface on-screen AND log, so we finally learn the
/// real on-device answer instead of guessing. Every field is an observed
/// fact, not an assumption.
struct PlaybackDiagnostic: Equatable {
    /// e.g. "Speaker" or a Bluetooth port name like "AirPods Pro".
    var route: String = "—"
    /// True once `AVAudioSession.setActive(true)` returned without throwing.
    var sessionActivated = false
    /// True once the utterance rendered to a non-empty file.
    var fileRendered = false
    /// Rendered file duration in seconds (0 until rendered).
    var fileDuration: TimeInterval = 0
    /// Rendered file size in bytes.
    var fileBytes: Int = 0
    /// `AVAudioPlayer.isPlaying` at the moment playback was kicked off.
    var isPlaying = false
    /// Last error string, if any step failed.
    var error: String?
    /// The audio was the phone's prepared Studio voice, not a render.
    var studio = false

    /// One compact, watch-readable line. Route first — that's the question.
    var summary: String {
        var parts = ["Route: \(route)"]
        parts.append("session \(sessionActivated ? "on" : "FAIL")")
        if studio {
            parts.append(String(format: "studio %.1fs", fileDuration))
        } else if fileRendered {
            parts.append(String(format: "file %.1fs/%dB", fileDuration, fileBytes))
        } else {
            parts.append("file —")
        }
        parts.append("playing \(isPlaying ? "yes" : "no")")
        if let error, !error.isEmpty { parts.append("err: \(error)") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Rendered-file playback (the watch-speaker path, build 32)

/// Real playback path on the watch: synthesize each utterance to a temp audio
/// file with `AVSpeechSynthesizer.write(_:toBufferCallback:)`, then play the
/// file with `AVAudioPlayer`. `AVAudioPlayer` playing a local file routes to
/// the Apple Watch built-in speaker; live `AVSpeechSynthesizer.speak()` (build
/// 31) does NOT on Series 4+ (documented limitation). The synthesizer is kept
/// only for rendering-to-file and for the `willSpeakRangeOfSpeechString`
/// markers that fire during the WRITE — those drive the word highlight, which
/// we replay against `AVAudioPlayer.currentTime`. See the file header for the
/// full build 26→32 routing history.
///
/// This class adapts the file-render + AVAudioPlayer pipeline to the
/// transport-shaped `SpeakingSynthesizer` contract and fires the standard
/// `AVSpeechSynthesizerDelegate` callbacks (didStart / willSpeakRange /
/// didFinish / didCancel / didPause / didContinue) back to the model so the
/// model's transport + highlight logic is unchanged.
// `@preconcurrency` on the conformance: `SpeakingSynthesizer` inherits a
// main-actor requirement from `AVSpeechSynthesizerDelegate`, but this type
// renders off-main by design and hops through `onMain` itself. Checking is
// deferred to runtime here rather than isolating the render path.
final class RenderedSpeechSynthesizer: NSObject, @preconcurrency SpeakingSynthesizer, AVAudioPlayerDelegate {

    weak var delegate: AVSpeechSynthesizerDelegate?

    /// Callback for the self-diagnosing on-screen status. Invoked on the main
    /// queue after each render/playback attempt with the observed facts.
    var onDiagnostic: ((PlaybackDiagnostic) -> Void)?

    /// The audio-session shape playback uses, exposed for tests. The policy
    /// MUST stay `.default` (NOT `.longFormAudio`, which is Bluetooth-only on
    /// watchOS). Activation MUST stay the synchronous `setActive(true)` — the
    /// async `activate(options:completionHandler:)` is watchOS's long-form
    /// (Bluetooth-only) activation.
    struct AudioSessionSpec: Equatable {
        let category: AVAudioSession.Category
        let mode: AVAudioSession.Mode
        let policy: AVAudioSession.RouteSharingPolicy
    }

    static let audioSessionSpec = AudioSessionSpec(
        category: .playback,
        mode: .default,
        policy: .default
    )

    /// Used ONLY to render speech to a file (write) and to emit
    /// willSpeakRange markers — never to play audio (speak() can't drive the
    /// Series-4+ speaker).
    private let synthesizer = AVSpeechSynthesizer()

    /// The real playback engine: an AVAudioPlayer over the rendered file.
    private var player: AVAudioPlayer?

    /// A dummy synthesizer instance used purely to satisfy the
    /// `AVSpeechSynthesizerDelegate` method signatures when we forward
    /// callbacks to the model (the model only reads transport state + the
    /// character range, never the synthesizer identity).
    private let callbackSource = AVSpeechSynthesizer()

    /// The utterance currently being rendered/played (for delegate forwarding).
    private var activeUtterance: AVSpeechUtterance?

    /// The render's word-marker delegate. `AVSpeechSynthesizer.delegate` is
    /// weak, and a delegate held only by `renderToFile`'s locals was freed
    /// as soon as that function returned — while the asynchronous render was
    /// still delivering `willSpeakRange` callbacks to it. The watch app then
    /// died in `objc_retain` inside TextToSpeech on the first Play (seen in
    /// the watch UI tests, 2026-10-09). Each render's delegate is held here
    /// until that render resolves (a new Play can start before the last ends).
    private var renderMarkerDelegates: [ObjectIdentifier: AVSpeechSynthesizerDelegate] = [:]

    /// Word markers captured DURING the render, mapped to audio time offsets,
    /// replayed against AVAudioPlayer.currentTime during playback.
    private var wordSchedule: [(time: TimeInterval, range: NSRange)] = []
    private var nextWordIndex = 0
    nonisolated(unsafe) private var highlightTimer: Timer?

    /// Temp files we created, deleted on stop/dealloc to avoid clutter.
    nonisolated(unsafe) private var renderedFileURL: URL?

    /// Studio audio the phone sent for the document being read. When it has
    /// the passage, that clip plays instead of a system-voice render; passages
    /// it lacks still render as before.
    var studioLibrary: StudioPackLibrary?
    var studioSpeechID: UUID?

    deinit {
        highlightTimer?.invalidate()
        cleanupRenderedFile()
    }

    // MARK: SpeakingSynthesizer

    /// Render the utterance to a file, then play the file with AVAudioPlayer.
    /// The session activates synchronously; rendering completes on the
    /// render's sentinel callback, after which AVAudioPlayer starts and the
    /// highlight timer + AVAudioPlayer delegate carry it the rest of the way.
    func speak(_ utterance: AVSpeechUtterance) {
        stopPlaybackOnly()
        activeUtterance = utterance

        var diag = PlaybackDiagnostic()
        diag.sessionActivated = activateAudioSession(into: &diag)

        if let speechID = studioSpeechID,
           let match = studioLibrary?.clip(speechID: speechID, text: utterance.speechString) {
            diag.fileRendered = true
            diag.fileDuration = match.duration
            diag.studio = true
            wordSchedule = match.words.map { (time: $0.start, range: $0.range) }
            startPlaying(
                fileURL: match.url, utterance: utterance,
                rate: Self.playerRate(for: utterance), diag: &diag
            )
            return
        }

        renderToFile(utterance) { [weak self] result in
            guard let self else { return }
            switch result {
            case let .success(rendered):
                diag.fileRendered = true
                diag.fileDuration = rendered.duration
                diag.fileBytes = rendered.bytes
                self.wordSchedule = rendered.wordTimings
                self.startPlaying(fileURL: rendered.url, utterance: utterance, rate: 1, diag: &diag)
            case let .failure(error):
                diag.error = self.shortError(error)
                miSpeaksTTSLog.error(
                    "render-to-file failed: \(String(describing: error), privacy: .public)"
                )
                self.publishDiagnostic(diag)
                // Surface as a cancel so the model clears transport state and
                // the user sees the on-screen reason instead of a stuck button.
                self.forward { $0.speechSynthesizer?(self.callbackSource, didCancel: utterance) }
            }
        }
    }

    @discardableResult
    func pauseSpeaking(at boundary: AVSpeechBoundary) -> Bool {
        guard let player, player.isPlaying else { return false }
        player.pause()
        highlightTimer?.invalidate()
        if let utterance = activeUtterance {
            forward { $0.speechSynthesizer?(self.callbackSource, didPause: utterance) }
        }
        return true
    }

    @discardableResult
    func continueSpeaking() -> Bool {
        guard let player else { return false }
        let resumed = player.play()
        if resumed {
            startHighlightTimer()
            if let utterance = activeUtterance {
                forward { $0.speechSynthesizer?(self.callbackSource, didContinue: utterance) }
            }
        }
        return resumed
    }

    @discardableResult
    func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool {
        let wasActive = player != nil
        let utterance = activeUtterance
        stopPlaybackOnly()
        if wasActive, let utterance {
            // Match AVSpeechSynthesizer: stopping mid-utterance reports cancel.
            forward { $0.speechSynthesizer?(self.callbackSource, didCancel: utterance) }
        }
        return wasActive
    }

    // MARK: Rendering to a file

    private struct RenderedAudio {
        let url: URL
        let duration: TimeInterval
        let bytes: Int
        let wordTimings: [(time: TimeInterval, range: NSRange)]
    }

    /// Synthesize `utterance` into a temp .caf using
    /// `write(_:toBufferCallback:)`. Word markers are captured via the
    /// delegate during the write and converted to audio times once the
    /// render completes. The zero-length buffer is the render-complete
    /// sentinel.
    private func renderToFile(
        _ utterance: AVSpeechUtterance,
        completion: @escaping (Result<RenderedAudio, Error>) -> Void
    ) {
        let url = Self.makeTempFileURL()
        var audioFile: AVAudioFile?
        var fileError: Error?
        var sampleRate: Double = 0
        var bytesPerFrame = 0
        let captured = RenderCapture()
        var resolved = false

        // Capture willSpeakRange markers that fire DURING the write. We record
        // the frame count written so far as each marker's audio position, so
        // the same word ranges can be replayed against AVAudioPlayer.currentTime
        // while the rendered file plays.
        let markerDelegate = RenderMarkerDelegate { range in
            captured.append(range: range)
        }
        // The `write` buffer callback is delivered ASYNCHRONOUSLY (verified:
        // it needs a run-loop window to fire) and finishes with a zero-length
        // sentinel buffer. We resolve `completion` ONCE — on the sentinel, or
        // as soon as a write/file error occurs — never on a fixed delay.
        let resolveOnce: (Result<RenderedAudio, Error>) -> Void = { [weak self] result in
            guard !resolved else { return }
            resolved = true
            self?.synthesizer.delegate = nil
            audioFile = nil // flush/close the file before anyone reads it
            DispatchQueue.main.async {
                self?.renderMarkerDelegates[ObjectIdentifier(markerDelegate)] = nil
                completion(result)
            }
        }

        renderMarkerDelegates[ObjectIdentifier(markerDelegate)] = markerDelegate
        synthesizer.delegate = markerDelegate

        synthesizer.write(utterance) { [weak self] buffer in
            guard let self else { return }
            guard let pcm = buffer as? AVAudioPCMBuffer else { return }
            if pcm.frameLength == 0 {
                // Render-complete sentinel.
                if let fileError {
                    self.tryRemove(url)
                    resolveOnce(.failure(fileError))
                    return
                }
                guard captured.frameCount > 0, sampleRate > 0 else {
                    self.tryRemove(url)
                    resolveOnce(.failure(RenderError.emptyRender))
                    return
                }
                audioFile = nil // flush/close so the size + AVAudioPlayer see all frames
                let duration = Double(captured.frameCount) / sampleRate
                let bytes = ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? Int) ?? 0
                let timings = Self.wordTimings(
                    markers: captured.markers,
                    totalFrames: Int(captured.frameCount),
                    bytesPerFrame: max(bytesPerFrame, 1),
                    sampleRate: sampleRate
                )
                self.renderedFileURL = url
                resolveOnce(.success(RenderedAudio(
                    url: url,
                    duration: duration,
                    bytes: bytes,
                    wordTimings: timings.isEmpty
                        ? Self.estimatedWordTimings(for: utterance.speechString, duration: duration)
                        : timings
                )))
                return
            }
            if audioFile == nil {
                do {
                    audioFile = try AVAudioFile(
                        forWriting: url,
                        settings: pcm.format.settings,
                        commonFormat: pcm.format.commonFormat,
                        interleaved: pcm.format.isInterleaved
                    )
                    sampleRate = pcm.format.sampleRate
                    bytesPerFrame = Int(pcm.format.streamDescription.pointee.mBytesPerFrame)
                } catch {
                    fileError = error
                    return
                }
            }
            do {
                try audioFile?.write(from: pcm)
                captured.advance(by: pcm.frameLength)
            } catch {
                fileError = error
            }
        }
    }

    private enum RenderError: Error { case emptyRender }

    // MARK: Playing the rendered file

    /// A system-voice render already carries the utterance's rate; recorded
    /// Studio audio is at natural speed, so the player applies it instead.
    static func playerRate(for utterance: AVSpeechUtterance) -> Float {
        let multiplier = utterance.rate / AVSpeechUtteranceDefaultSpeechRate
        return min(max(multiplier, 0.5), 2.0)
    }

    private func startPlaying(
        fileURL: URL, utterance: AVSpeechUtterance, rate: Float, diag: inout PlaybackDiagnostic
    ) {
        do {
            let avPlayer = try AVAudioPlayer(contentsOf: fileURL)
            if WatchScreenshotMode.isUITest { avPlayer.volume = 0 }   // silent UI tests
            avPlayer.delegate = self
            if rate != 1 {
                avPlayer.enableRate = true
                avPlayer.rate = rate
            }
            avPlayer.prepareToPlay()
            let started = avPlayer.play()
            self.player = avPlayer
            let isPlaying = avPlayer.isPlaying
            let route = Self.currentRouteDescription()
            diag.isPlaying = isPlaying
            diag.route = route
            if !started {
                let prefix = diag.error.map { $0 + "; " } ?? ""
                diag.error = prefix + "play() returned false"
            }
            let duration = avPlayer.duration
            miSpeaksTTSLog.log(
                "AVAudioPlayer play()=\(started, privacy: .public) isPlaying=\(isPlaying, privacy: .public) route=\(route, privacy: .public) dur=\(duration, privacy: .public)"
            )
            publishDiagnostic(diag)
            nextWordIndex = 0
            forward { $0.speechSynthesizer?(self.callbackSource, didStart: utterance) }
            startHighlightTimer()
        } catch {
            diag.error = shortError(error)
            miSpeaksTTSLog.error("AVAudioPlayer init failed: \(String(describing: error), privacy: .public)")
            publishDiagnostic(diag)
            forward { $0.speechSynthesizer?(self.callbackSource, didCancel: utterance) }
        }
    }

    // MARK: Word-highlight replay (markers → AVAudioPlayer.currentTime)

    private func startHighlightTimer() {
        highlightTimer?.invalidate()
        let timer = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickHighlight() }
        }
        RunLoop.main.add(timer, forMode: .common)
        highlightTimer = timer
    }

    private func tickHighlight() {
        guard let player, let utterance = activeUtterance else { return }
        let now = player.currentTime
        while nextWordIndex < wordSchedule.count, wordSchedule[nextWordIndex].time <= now {
            let range = wordSchedule[nextWordIndex].range
            forward {
                $0.speechSynthesizer?(
                    self.callbackSource,
                    willSpeakRangeOfSpeechString: range,
                    utterance: utterance
                )
            }
            nextWordIndex += 1
        }
    }

    // MARK: AVAudioPlayerDelegate

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        highlightTimer?.invalidate()
        highlightTimer = nil
        let utterance = activeUtterance
        self.player = nil
        cleanupRenderedFile()
        if let utterance {
            forward { $0.speechSynthesizer?(self.callbackSource, didFinish: utterance) }
        }
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        miSpeaksTTSLog.error("AVAudioPlayer decode error: \(String(describing: error), privacy: .public)")
        let utterance = activeUtterance
        stopPlaybackOnly()
        if let utterance {
            forward { $0.speechSynthesizer?(self.callbackSource, didCancel: utterance) }
        }
    }

    // MARK: Session

    /// Synchronous activation of the documented watch-speaker session shape.
    /// NEVER the async activate(options:) long-form API — see audioSessionSpec.
    /// Returns whether setActive succeeded and records the route into `diag`.
    private func activateAudioSession(into diag: inout PlaybackDiagnostic) -> Bool {
        let session = AVAudioSession.sharedInstance()
        let spec = Self.audioSessionSpec
        var activated = false
        do {
            try session.setCategory(spec.category, mode: spec.mode, policy: spec.policy, options: [])
            try session.setActive(true)
            activated = true
            miSpeaksTTSLog.log("setActive(true) OK")
        } catch {
            diag.error = shortError(error)
            miSpeaksTTSLog.error("setActive failed: \(String(describing: error), privacy: .public)")
        }
        let route = Self.currentRouteDescription()
        diag.route = route
        miSpeaksTTSLog.log("route after activate: \(route, privacy: .public)")
        return activated
    }

    /// Human-readable description of the current audio output route. Reports
    /// the friendly "Speaker" for the built-in speaker, else the Bluetooth (or
    /// other) port name — exactly what the user needs to read off the watch.
    static func currentRouteDescription() -> String {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        guard !outputs.isEmpty else { return "none" }
        return outputs.map { output -> String in
            if output.portType == .builtInSpeaker { return "Speaker" }
            return output.portName.isEmpty ? output.portType.rawValue : output.portName
        }.joined(separator: ", ")
    }

    // MARK: Teardown helpers

    /// Stop AVAudioPlayer + highlight timer WITHOUT firing a delegate callback
    /// (used when re-speaking or tearing down internally).
    private func stopPlaybackOnly() {
        highlightTimer?.invalidate()
        highlightTimer = nil
        player?.stop()
        player = nil
        nextWordIndex = 0
        wordSchedule = []
        cleanupRenderedFile()
    }

    nonisolated private func cleanupRenderedFile() {
        if let url = renderedFileURL {
            tryRemove(url)
            renderedFileURL = nil
        }
    }

    nonisolated private func tryRemove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    private func publishDiagnostic(_ diag: PlaybackDiagnostic) {
        let cb = onDiagnostic
        DispatchQueue.main.async { cb?(diag) }
    }

    private func forward(_ body: @escaping (AVSpeechSynthesizerDelegate) -> Void) {
        guard let delegate else { return }
        DispatchQueue.main.async { body(delegate) }
    }

    private func shortError(_ error: Error) -> String {
        let ns = error as NSError
        return "\(ns.domain) \(ns.code)"
    }

    private static func makeTempFileURL() -> URL {
        let name = "mispeaks-tts-\(UUID().uuidString).caf"
        return URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(name)
    }

    // MARK: - Pure word-timing helpers (unit-tested)

    /// Pure conversion of word markers to playback times.
    ///
    /// `offset` is documented as a BYTE offset into the rendered audio, but
    /// several OS versions report frame counts instead. Both interpretations
    /// are computed and the one that lands the last word latest while staying
    /// inside the rendered audio wins — self-correcting either way.
    static func wordTimings(
        markers: [(offset: Int, range: NSRange)],
        totalFrames: Int,
        bytesPerFrame: Int,
        sampleRate: Double
    ) -> [(time: TimeInterval, range: NSRange)] {
        guard sampleRate > 0, totalFrames > 0, !markers.isEmpty else { return [] }
        let maxOffset = markers.map(\.offset).max() ?? 0
        var divisor = Double(max(bytesPerFrame, 1))
        var bestLastTime = -1.0
        for candidate in Set([Double(max(bytesPerFrame, 1)), 1.0]) {
            let lastFrames = Double(maxOffset) / candidate
            if lastFrames <= Double(totalFrames) * 1.02, lastFrames > bestLastTime {
                bestLastTime = lastFrames
                divisor = candidate
            }
        }
        return markers
            .map { (time: Double($0.offset) / divisor / sampleRate, range: $0.range) }
            .sorted { $0.time < $1.time }
    }

    /// Fallback when a voice produces no word markers: even spacing.
    static func estimatedWordTimings(
        for text: String,
        duration: TimeInterval
    ) -> [(time: TimeInterval, range: NSRange)] {
        guard duration > 0 else { return [] }
        let nsText = text as NSString
        var ranges: [NSRange] = []
        nsText.enumerateSubstrings(
            in: NSRange(location: 0, length: nsText.length),
            options: [.byWords, .substringNotRequired]
        ) { _, range, _, _ in
            ranges.append(range)
        }
        guard !ranges.isEmpty else { return [] }
        let step = duration / Double(ranges.count)
        return ranges.enumerated().map { (time: Double($0.offset) * step, range: $0.element) }
    }
}

/// Tiny delegate that captures `willSpeakRangeOfSpeechString` markers during
/// the offline render (the only callback that fires during `write`).
/// The render's frame count and word markers, written by the write buffer
/// callback and read/appended by the marker delegate. Those are two different
/// AVFoundation callbacks, so the state is locked rather than assumed serial —
/// as captured `var`s it was an unsynchronised race that Swift 5 did not see.
private final class RenderCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var _markers: [(offset: Int, range: NSRange)] = []
    private var _frames: AVAudioFrameCount = 0

    func append(range: NSRange) {
        lock.withLock { _markers.append((offset: Int(_frames), range: range)) }
    }
    func advance(by frames: AVAudioFrameCount) {
        lock.withLock { _frames += frames }
    }
    var frameCount: AVAudioFrameCount { lock.withLock { _frames } }
    var markers: [(offset: Int, range: NSRange)] { lock.withLock { _markers } }
}

private final class RenderMarkerDelegate: NSObject, AVSpeechSynthesizerDelegate {
    private let onMarker: @Sendable (NSRange) -> Void
    init(onMarker: @escaping @Sendable (NSRange) -> Void) { self.onMarker = onMarker }
    func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        willSpeakRangeOfSpeechString characterRange: NSRange,
        utterance: AVSpeechUtterance
    ) {
        onMarker(characterRange)
    }
}

// MARK: - Now Playing (Smart Stack truthfulness)

/// Pure mapping from player state to the MPNowPlayingInfoCenter payload —
/// hermetic-testable without touching the system center.
enum NowPlayingMapping {
    static func info(title: String, isPlaying: Bool, position: Int, length: Int) -> [String: Any] {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if length > 0 {
            let fraction = min(max(Double(position) / Double(length), 0), 1)
            info[MPNowPlayingInfoPropertyPlaybackProgress] = Float(fraction)
        }
        return info
    }
}

/// Sink for Now Playing state so tests can observe updates without the
/// system MPNowPlayingInfoCenter.
protocol NowPlayingUpdating: AnyObject {
    func update(title: String, isPlaying: Bool, position: Int, length: Int)
    func clear()
}

/// Publishes player state to MPNowPlayingInfoCenter and answers remote
/// commands (play/pause/toggle + next/previous sentence) so the watchOS
/// Smart Stack Now Playing tile reflects playing vs. paused truthfully.
final class NowPlayingController: NowPlayingUpdating {
    private weak var player: WatchPlayerModel?
    private var commandTargets: [(MPRemoteCommand, Any)] = []

    init(player: WatchPlayerModel) {
        self.player = player
        let center = MPRemoteCommandCenter.shared()
        register(center.playCommand) { $0.play() }
        register(center.pauseCommand) { $0.pause() }
        register(center.togglePlayPauseCommand) { player in
            if player.isSpeaking { player.pause() } else { player.play() }
        }
        register(center.nextTrackCommand) { $0.skipForward() }
        register(center.previousTrackCommand) { $0.skipBackward() }
    }

    deinit {
        for (command, target) in commandTargets {
            command.removeTarget(target)
        }
    }

    private func register(_ command: MPRemoteCommand, action: @escaping @MainActor (WatchPlayerModel) -> Void) {
        command.isEnabled = true
        let target = command.addTarget { [weak self] _ in
            guard let player = self?.player else { return .commandFailed }
            Task { @MainActor in action(player) }
            return .success
        }
        commandTargets.append((command, target))
    }

    func update(title: String, isPlaying: Bool, position: Int, length: Int) {
        MPNowPlayingInfoCenter.default().nowPlayingInfo =
            NowPlayingMapping.info(title: title, isPlaying: isPlaying, position: position, length: length)
    }

    func clear() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
}

// MARK: - Player model

@MainActor
final class WatchPlayerModel: NSObject, ObservableObject {

    @Published private(set) var sentences: [SentenceParser.Sentence] = []
    @Published private(set) var currentSentenceIndex: Int = 0
    /// Word range within the *current sentence's* text (reader animation).
    @Published private(set) var currentWordRange: NSRange?
    @Published private(set) var isSpeaking = false
    @Published private(set) var isPaused = false
    /// User-facing reason the last play attempt produced no audio.
    @Published private(set) var playbackError: String?
    /// Non-fatal, user-visible note about voice resolution (e.g. a Personal
    /// Voice that can't speak on this device falling back to the default).
    @Published private(set) var voiceNotice: String?
    /// SELF-DIAGNOSING on-screen status: the ACTUAL runtime facts of the last
    /// playback attempt (output route, file render, session, isPlaying, error)
    /// so the user can read the real output route off the watch and report it.
    /// Always-on (Release too), not gated behind #if DEBUG.
    @Published private(set) var diagnostic: PlaybackDiagnostic?
    /// The Studio voice the phone sent for this document, if any.
    @Published private(set) var studioVoiceName: String?

    private(set) var speechID: UUID?
    private(set) var text: String = ""
    private(set) var playbackPosition: Int = 0

    /// Called whenever playback position advances (wired to progress sync).
    var onProgress: ((UUID, Int) -> Void)?

    /// Voice preference: identifier wins (watch settings), name is the
    /// legacy fallback. Missing/unknown values fall back to system default.
    var preferredVoiceIdentifier: String?
    var preferredVoiceName: String?
    /// Last-line guard: a resolved voice that can't actually speak on this
    /// device (Personal Voice without authorization) is dropped with a
    /// visible notice instead of producing a silent fallback. Injectable
    /// for tests.
    var voiceUsable: (AVSpeechSynthesisVoice) -> Bool = { VoiceCatalog.isUsable($0) }
    /// Speed multiplier over the system default rate (matches the phone's
    /// SpeakEasy.playbackSpeed semantics). 1.0 = default.
    var playbackSpeedMultiplier: Float = 1.0

    /// Title published to the system Now Playing tile.
    var nowPlayingTitle: String = "Mi Speaks"
    /// Injectable for tests; the real controller talks to MPNowPlayingInfoCenter.
    var nowPlaying: NowPlayingUpdating?

    private let synthesizer: SpeakingSynthesizer
    private let rendered: RenderedSpeechSynthesizer
    /// Where synced Studio audio is looked up. Nil turns it off.
    var studioLibrary: StudioPackLibrary? = nil {
        didSet {
            rendered.studioLibrary = studioLibrary
            refreshStudio()
        }
    }
    private var isStopping = false
    /// True between a crown/skip scrub that interrupted speech and its commit.
    private var isScrubbing = false
    private var resumeAfterScrub = false
    /// False in tests (mocked synthesizer): skip real audio plumbing.
    private let managesAudioSession: Bool

    init(synthesizer: SpeakingSynthesizer? = nil, managesAudioSession: Bool? = nil) {
        let isMocked = synthesizer != nil
        // Real playback is render-to-file + AVAudioPlayer (build 32). Live
        // AVSpeechSynthesizer.speak() (build 31) can't drive the Series-4+
        // watch speaker — a documented limitation — so we synthesize each
        // sentence to a temp file and play it with AVAudioPlayer, which DOES
        // route to the built-in speaker. See RenderedSpeechSynthesizer and
        // the file header for the build 26→32 history.
        let rendered = RenderedSpeechSynthesizer()
        self.synthesizer = synthesizer ?? rendered
        self.rendered = rendered
        self.managesAudioSession = managesAudioSession ?? !isMocked
        super.init()
        self.synthesizer.delegate = self
        // Wire the self-diagnosing on-screen status from the real engine.
        rendered.onDiagnostic = { [weak self] diag in
            self?.diagnostic = diag
        }
        if self.managesAudioSession {
            self.nowPlaying = NowPlayingController(player: self)
        }
    }

    /// True when playback goes through the real render-to-file + AVAudioPlayer
    /// engine (the build-32 fix); exposed for tests.
    var usesRenderedFilePlayback: Bool { synthesizer is RenderedSpeechSynthesizer }

    var progressPercentage: Int {
        guard text.count > 0 else { return 0 }
        return min(Int(Double(playbackPosition) / Double(text.count) * 100), 100)
    }

    // MARK: - Loading

    func load(speechID: UUID, text: String, position: Int) {
        if isSpeaking || isPaused {
            stop()
        }
        self.speechID = speechID
        self.text = text
        self.sentences = SentenceParser.parse(text)
        self.playbackPosition = min(max(0, position), text.count)
        self.currentSentenceIndex = SentenceParser.sentenceIndex(for: self.playbackPosition, in: sentences)
        self.currentWordRange = nil
        self.playbackError = nil
        self.voiceNotice = nil
        rendered.studioSpeechID = speechID
        refreshStudio()
    }

    /// Re-read what Studio audio is held for this document (a pack may have
    /// arrived while it was open). Takes effect from the next passage.
    func refreshStudio() {
        guard let speechID else { studioVoiceName = nil; return }
        studioVoiceName = studioLibrary?.voiceName(for: speechID)
    }

    /// Deterministic mid-read state for App Store screenshots (see
    /// `WatchScreenshotMode`): renders as if `word` in sentence
    /// `sentenceIndex` were being spoken right now — without making a sound.
    /// No utterance is queued, so transport stays inert.
    func primeForScreenshot(sentenceIndex: Int, highlighting word: String) {
        guard sentences.indices.contains(sentenceIndex) else { return }
        currentSentenceIndex = sentenceIndex
        let sentence = sentences[sentenceIndex].text as NSString
        let found = sentence.range(of: word)
        let range = found.location != NSNotFound
            ? found
            : NSRange(location: 0, length: min(8, sentence.length))
        currentWordRange = range
        playbackPosition = sentences[sentenceIndex].range.location + range.location
        isSpeaking = true
    }

    // MARK: - Transport

    func play() {
        guard !sentences.isEmpty, !text.isEmpty else {
            playbackError = "Nothing to play yet. Open Mi Speaks on iPhone while online to sync this speech."
            return
        }
        if isPaused {
            resume()
            return
        }
        guard !isSpeaking else { return }
        playbackError = nil
        isStopping = false
        if currentSentenceIndex < 0 || currentSentenceIndex >= sentences.count {
            currentSentenceIndex = 0
        }
        // RenderedSpeechSynthesizer renders the sentence to a file and plays
        // it with AVAudioPlayer; speak() enqueues that pipeline synchronously
        // and the AVAudioPlayer delegate + highlight timer drive the rest.
        speakCurrentSentence()
        publishNowPlaying()
        if studioVoiceName != nil, let speechID, let library = studioLibrary {
            DispatchQueue.global(qos: .utility).async { library.markUsed(speechID) }
        }
    }

    func pause() {
        isPaused = true
        isSpeaking = false
        synthesizer.pauseSpeaking(at: .word)
        reportProgress()
        publishNowPlaying()
    }

    func resume() {
        isPaused = false
        isSpeaking = true
        synthesizer.continueSpeaking()
        publishNowPlaying()
    }

    func stop() {
        isPaused = false
        isSpeaking = false
        isStopping = true
        isScrubbing = false
        resumeAfterScrub = false
        synthesizer.stopSpeaking(at: .immediate)
        reportProgress()
        nowPlaying?.clear()
    }

    // MARK: - Scrubbing (crown detents + skip buttons)

    /// Move the read head to a sentence. While speaking, the current
    /// utterance stops and `commitScrub()` resumes speech at the new sentence
    /// (the view debounces the commit so crown detents don't restart speech
    /// on every click). Idle/paused scrubs just reposition.
    func scrub(to index: Int) {
        guard !sentences.isEmpty else { return }
        let clamped = min(max(index, 0), sentences.count - 1)
        if !isScrubbing {
            resumeAfterScrub = isSpeaking && !isPaused
            if isSpeaking || isPaused {
                isScrubbing = true
                synthesizer.stopSpeaking(at: .immediate)
            }
            if isPaused {
                // The paused utterance is gone; settle into idle at the new spot.
                isPaused = false
                isSpeaking = false
            }
        }
        currentSentenceIndex = clamped
        currentWordRange = nil
        playbackPosition = sentences[clamped].range.location
        reportProgress()
        publishNowPlaying()
    }

    /// Finish a scrub gesture: resume speech at the new sentence if the
    /// scrub interrupted active playback.
    func commitScrub() {
        let shouldResume = resumeAfterScrub
        isScrubbing = false
        resumeAfterScrub = false
        guard shouldResume else { return }
        isPaused = false
        speakCurrentSentence()
    }

    func skipForward() {
        scrub(to: currentSentenceIndex + 1)
        commitScrub()
    }

    func skipBackward() {
        scrub(to: currentSentenceIndex - 1)
        commitScrub()
    }

    // MARK: - Live preference changes

    /// Apply a new voice IMMEDIATELY: mid-speech the current sentence
    /// restarts in the new voice (reusing the scrub machinery — stop, then
    /// resume at the same sentence); idle/paused playback simply uses it on
    /// the next utterance.
    func applyVoice(identifier: String?) {
        let normalized = (identifier?.isEmpty ?? true) ? nil : identifier
        guard normalized != preferredVoiceIdentifier else { return }
        preferredVoiceIdentifier = normalized
        voiceNotice = nil
        restartCurrentSentenceIfActive()
    }

    /// Apply a new speed immediately, with the same restart semantics.
    func applySpeed(multiplier: Float) {
        guard multiplier != playbackSpeedMultiplier else { return }
        playbackSpeedMultiplier = multiplier
        restartCurrentSentenceIfActive()
    }

    private func restartCurrentSentenceIfActive() {
        guard isSpeaking, !isPaused, !sentences.isEmpty else { return }
        scrub(to: currentSentenceIndex)
        commitScrub()
    }

    // MARK: - Internals

    private func speakCurrentSentence() {
        guard currentSentenceIndex >= 0, currentSentenceIndex < sentences.count else { return }
        let utterance = AVSpeechUtterance(string: sentences[currentSentenceIndex].text)
        if let voice = resolvePreferredVoice() {
            utterance.voice = voice
        }
        if playbackSpeedMultiplier != 1.0 {
            utterance.rate = min(
                AVSpeechUtteranceMaximumSpeechRate,
                AVSpeechUtteranceDefaultSpeechRate * playbackSpeedMultiplier
            )
        }
        synthesizer.speak(utterance)
    }

    /// Resolve the preferred voice, refusing voices that can't actually
    /// speak on this device (Personal Voice without per-device
    /// authorization — watchOS reports .unsupported). Returning nil keeps
    /// the system default voice; the refusal is surfaced via `voiceNotice`.
    private func resolvePreferredVoice() -> AVSpeechSynthesisVoice? {
        var resolved: AVSpeechSynthesisVoice?
        if let identifier = preferredVoiceIdentifier,
           let voice = AVSpeechSynthesisVoice(identifier: identifier) {
            resolved = voice
        } else if let name = preferredVoiceName,
                  let voice = AVSpeechSynthesisVoice.speechVoices().first(where: { $0.name == name }) {
            resolved = voice
        }
        guard let resolved else { return nil }
        guard voiceUsable(resolved) else {
            onMain {
                self.voiceNotice = "\(resolved.name) can't speak on this device — using the default voice."
            }
            return nil
        }
        return resolved
    }

    private func reportProgress() {
        if let speechID {
            onProgress?(speechID, playbackPosition)
        }
    }

    private func publishNowPlaying() {
        guard !text.isEmpty else {
            nowPlaying?.clear()
            return
        }
        nowPlaying?.update(
            title: nowPlayingTitle,
            isPlaying: isSpeaking && !isPaused,
            position: playbackPosition,
            length: text.count
        )
    }

    nonisolated private func onMain(_ work: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { work() }
        } else {
            Task { @MainActor in work() }
        }
    }
}

// MARK: - AVSpeechSynthesizerDelegate
//
// The real engine (RenderedSpeechSynthesizer) fires these callbacks while an
// AVAudioPlayer plays the rendered file: didStart when the file starts,
// willSpeakRange from the marker-replay timer against AVAudioPlayer.currentTime,
// didFinish from audioPlayerDidFinishPlaying. The mock fires them directly.

extension WatchPlayerModel: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        onMain {
            self.isSpeaking = true
            self.isPaused = false
            // Audio is really flowing — clear any stale playback error.
            self.playbackError = nil
            self.publishNowPlaying()
            // QA route check (logged in Release too, so the route is
            // retrievable from `log show`/Console on REAL hardware). The
            // authoritative route is the one in `diagnostic` (captured at
            // AVAudioPlayer.play()); this log line is a backstop.
            let route = RenderedSpeechSynthesizer.currentRouteDescription()
            miSpeaksTTSLog.log("didStart — AVAudioPlayer route: \(route, privacy: .public)")
            #if DEBUG
            Swift.print("MiSpeaks TTS didStart — AVAudioPlayer route: \(route)")
            #endif
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didPause utterance: AVSpeechUtterance) {
        onMain {
            self.isPaused = true
            self.isSpeaking = false
            self.publishNowPlaying()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didContinue utterance: AVSpeechUtterance) {
        onMain {
            self.isPaused = false
            self.isSpeaking = true
            self.publishNowPlaying()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        onMain {
            miSpeaksTTSLog.log("didCancel (scrubbing=\(self.isScrubbing, privacy: .public))")
            // Scrub interruptions keep transport state; commitScrub resumes.
            guard !self.isScrubbing else { return }
            self.isSpeaking = false
            self.isPaused = false
            self.currentWordRange = nil
            self.publishNowPlaying()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        onMain {
            guard self.currentSentenceIndex < self.sentences.count else { return }
            // Reader animation: highlight the word inside the current sentence.
            self.currentWordRange = characterRange
            #if DEBUG
            let sentence = self.sentences[self.currentSentenceIndex].text as NSString
            if characterRange.location + characterRange.length <= sentence.length {
                let word = sentence.substring(with: characterRange)
                Swift.print("MiSpeaks TTS word tick: \"\(word)\" \(characterRange)")
                miSpeaksTTSLog.log("word tick: \(word, privacy: .public) \(NSStringFromRange(characterRange), privacy: .public)")
            }
            #endif
            // Track absolute position for cross-device resume.
            let sentenceStart = self.sentences[self.currentSentenceIndex].range.location
            self.playbackPosition = sentenceStart + characterRange.location
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        onMain {
            miSpeaksTTSLog.log("didFinish (scrubbing=\(self.isScrubbing, privacy: .public))")
            if self.isScrubbing { return }
            self.currentWordRange = nil

            if !self.isStopping {
                // Mark the finished sentence fully read.
                if self.currentSentenceIndex < self.sentences.count {
                    let range = self.sentences[self.currentSentenceIndex].range
                    self.playbackPosition = range.location + range.length
                }
                self.reportProgress()

                let nextIndex = self.currentSentenceIndex + 1
                if nextIndex < self.sentences.count {
                    self.currentSentenceIndex = nextIndex
                    self.speakCurrentSentence()
                    self.publishNowPlaying()
                    return
                }

                // Finished the whole speech.
                self.playbackPosition = self.text.count
                self.reportProgress()
            }

            self.isStopping = false
            self.isSpeaking = false
            self.isPaused = false
            self.publishNowPlaying()
            // The session stays active between sentences and after the
            // speech ends — deactivating .playback mid-chain was a source
            // of the build-26 "silent play" class of bugs.
        }
    }
}
