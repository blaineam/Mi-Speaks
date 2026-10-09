//
//  VoicePreviewer.swift
//  Mi Speaks
//
//  Short spoken sample ("Hi, I'm <name>.") for the voice pickers. Owns its
//  own synthesizer on a PRIVATE audio session (usesApplicationAudioSession =
//  false) so previews auto-activate, duck any current playback, and never
//  disturb the player's session state on either platform.
//
//  A new preview always stops the previous one first. Compiled into both the
//  iOS app and the watch app; tests inject a MockSpeakingSynthesizer.
//

import AVFoundation
import Foundation

final class VoicePreviewer: ObservableObject {

    private let synthesizer: SpeakingSynthesizer
    private(set) var isPreviewing = false

    init(synthesizer: SpeakingSynthesizer? = nil) {
        if let synthesizer {
            self.synthesizer = synthesizer
        } else {
            let real = AVSpeechSynthesizer()
            // Private, auto-managed session: activates on demand and
            // mixes/ducks instead of fighting the player's session.
            real.usesApplicationAudioSession = false
            self.synthesizer = real
        }
    }

    /// The sample line a preview speaks.
    static func sampleText(forVoiceNamed name: String) -> String {
        return String(localized: "Hi, I'm \(name).")
    }

    /// Speak a short sample with `voice`, stopping any running preview.
    /// `name` is used for the sample text so it works even when `voice`
    /// resolution failed (nil voice previews the system default).
    func preview(name: String, voice: AVSpeechSynthesisVoice?) {
        stop()
        let utterance = AVSpeechUtterance(string: Self.sampleText(forVoiceNamed: name))
        utterance.voice = voice
        #if DEBUG
        #if os(iOS)
        if UITestMode.isActive { utterance.volume = 0 }   // silent UI tests
        #else
        if WatchScreenshotMode.isUITest { utterance.volume = 0 }
        #endif
        #endif
        isPreviewing = true
        synthesizer.speak(utterance)
    }

    func preview(voice: AVSpeechSynthesisVoice) {
        preview(name: voice.name, voice: voice)
    }

    func stop() {
        if isPreviewing {
            synthesizer.stopSpeaking(at: .immediate)
            isPreviewing = false
        }
    }
}
