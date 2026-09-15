//
//  WebsiteSampleRenderer.swift
//  Mi Speaks
//
//  Renders the voice samples that play on wemiller.com/apps/mi-speaks/.
//
//  The page says every clip on it was generated on-device by the same engine
//  that ships in the app, and that claim is the whole point of the section —
//  so the clips have to come from a real device running the real
//  `KokoroSpeechEngine`, not from a desktop port or a voice actor. This is the
//  button that does it.
//
//  Output is 24 kHz mono WAV into the app's Documents directory, pulled off
//  with `xcrun devicectl device copy from` and encoded to AAC on the Mac
//  (ffmpeg, 48 kbps mono) — encoding on the phone would add an export path
//  that exists for no other reason.
//
//  DEBUG only, and reachable only from the Studio Voices lab screen.
//

#if DEBUG
import Foundation
import UIKit

enum WebsiteSampleRenderer {

    /// The passage every sample speaks.
    ///
    /// Chosen to say something true about the product in the time a visitor
    /// will actually listen for, and to contain "have read" — the past
    /// participle Kokoro used to pronounce "reed", which is what sent the
    /// previous set of clips back for a re-render.
    static let passage = """
        Every word you are hearing was made on this iPhone — no account, \
        no upload, nothing sent anywhere. Once you have read a book this way, \
        it is hard to go back.
        """

    /// The five voices on the page: American and British, female and male.
    static let voices = ["af_heart", "af_bella", "am_michael", "bf_emma", "bm_george"]

    static var outputDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("website-samples", isDirectory: true)
    }

    /// Launch-argument entry point, so a re-render is one devicectl command
    /// rather than a tap through Help into the lab screen. Rendering needs the
    /// GPU and so needs the foreground, which is why the idle timer is pinned
    /// for the duration — a screen lock mid-render gets the work aborted.
    static func runIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("-MiSpeaksRenderWebsiteSamples") else {
            return
        }
        // Say WHY when it declines. A silent bail here reads as "the render
        // ran and produced nothing", which is the one thing it must not be
        // mistaken for.
        guard StudioEngine.isAvailable else {
            Swift.print("WEBSITE-SAMPLES FAILED: no Studio engine on this build")
            return
        }
        guard StudioVoiceStore.isModelInstalled else {
            Swift.print("WEBSITE-SAMPLES FAILED: voice model not installed at \(StudioVoiceStore.root.path)")
            return
        }
        ForegroundState.shared.set(active: true)
        Task { @MainActor in
            UIApplication.shared.isIdleTimerDisabled = true
            // Fetch any pack this device is missing first. These five voices
            // are the ones the page publishes, so a missing pack is a reason
            // to go and get it, not a reason to render a different voice.
            let installer = StudioVoiceInstaller()
            for voice in voices where !StudioVoiceStore.isVoiceInstalled(voice) {
                Swift.print("WEBSITE-SAMPLES fetching voice pack \(voice)…")
                do { try await installer.fetchVoice(voice) }
                catch {
                    Swift.print("WEBSITE-SAMPLES FAILED: cannot fetch \(voice): \(error)")
                    UIApplication.shared.isIdleTimerDisabled = false
                    return
                }
            }
            DispatchQueue.global(qos: .userInitiated).async {
                // Resolve the engine here rather than capturing it from the
                // enclosing scope: `SpeechEngine` is a non-Sendable class
                // protocol, and this closure is @Sendable. `shared` is an
                // immutable global and both engines' inits only store
                // references — Kokoro's deliberately never touches MLX — so
                // building it on this queue is safe, and every caller still
                // gets the one engine the singleton exists to guarantee.
                let engine = StudioEngine.shared
                PhonemeSupplement.prepare()
                _ = try? engine.warmUp()
                renderAll(engine: engine) { Swift.print("WEBSITE-SAMPLES \($0)") }
                DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = false }
            }
        }
    }

    /// Render every sample. Blocking; call off the main thread.
    static func renderAll(
        engine: SpeechEngine,
        progress: @escaping (String) -> Void
    ) {
        let directory = outputDirectory
        try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true
        )
        for (index, voice) in voices.enumerated() {
            progress("rendering \(voice) (\(index + 1)/\(voices.count))…")
            let url = directory.appendingPathComponent("\(voice).wav")
            do {
                let clip = try engine.render(
                    sentence: passage, voice: voice, rate: 1, to: url
                )
                progress(String(format: "%@ → %.1fs", voice, clip.duration))
            } catch {
                progress("\(voice) FAILED: \(error)")
                return
            }
        }
        progress("done — \(directory.path)")
    }
}
#endif
