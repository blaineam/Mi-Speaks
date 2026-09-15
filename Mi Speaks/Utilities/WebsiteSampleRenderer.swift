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
