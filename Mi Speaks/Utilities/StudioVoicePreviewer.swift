//
//  StudioVoicePreviewer.swift
//  Mi Speaks
//
//  "Hi, I'm Heart." for Studio voices, matching what `VoicePreviewer` does for
//  the system voices.
//
//  Previewing a neural voice is a real render rather than a free system call,
//  but once the engine is warm a five-word sample takes a fraction of a second
//  — which is why warm-up happens when a voice is selected rather than on the
//  first tap of Play.
//
//  Main-thread affine rather than `@MainActor`, matching `ClipPlayer`: the
//  render has to happen off the main thread and neither the engine nor the
//  player is `Sendable`, so GCD is a better fit here than structured
//  concurrency.
//

import AVFoundation
import Foundation
import Kokoro

@MainActor
final class StudioVoicePreviewer: ObservableObject {

    /// The voice currently rendering or playing, for the picker's spinner.
    @Published private(set) var busyVoice: String?

    private let engine: SpeechEngine
    private let output = AVAudioPlayerOutput()

    init(engine: SpeechEngine = StudioEngine.shared) {
        self.engine = engine
    }

    #if DEBUG
    /// For the test that pins one engine per process.
    var engineForTesting: AnyObject { engine }
    #endif

    var isAvailable: Bool {
        StudioEngine.isAvailable && StudioVoiceStore.isModelInstalled
    }

    func preview(_ voice: StudioVoice) {
        guard isAvailable, busyVoice == nil else { return }
        guard StudioVoiceStore.isVoiceInstalled(voice.id) else { return }
        output.stop()
        busyVoice = voice.id

        let sentence = String(localized: "Hi, I'm \(voice.spokenName).")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("studio-preview-\(voice.id).wav")
        let box = EngineBox(engine)
        let voiceID = voice.id

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let rendered = (try? box.engine.render(
                sentence: sentence, voice: voiceID, rate: 1, to: url
            )) != nil

            Task { @MainActor in
                guard let self else { return }
                let output = self.output
                guard rendered else {
                    self.busyVoice = nil
                    return
                }
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
                try? AVAudioSession.sharedInstance().setActive(true)
                output.onFinish = { [weak self] in
                    DispatchQueue.main.async { self?.busyVoice = nil }
                }
                do {
                    try output.play(url: url, rate: 1)
                } catch {
                    self.busyVoice = nil
                }
            }
        }
    }

    func stop() {
        output.stop()
        busyVoice = nil
    }
}
