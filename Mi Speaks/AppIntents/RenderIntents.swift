//
//  RenderIntents.swift
//  Mi Speaks
//
//  RenderTTS: text or saved speech → audio file (offline, AVSpeechSynthesizer.write).
//  ExportSpeechSection: a sentence range of a saved speech → audio file.
//

import AppIntents
import AVFoundation
import Foundation
import UniformTypeIdentifiers

struct RenderTTSIntent: AppIntent {
    static let title: LocalizedStringResource = "Render Text to Audio"
    static let description = IntentDescription(
        "Renders text (or a saved speech) to an audio file using an on-device voice. Works offline.",
        categoryName: "Audio"
    )

    @Parameter(title: "Text", description: "Text to render. Leave empty to render a saved speech.")
    var text: String?

    @Parameter(title: "Speech", description: "A saved speech to render when no text is given.")
    var speech: SpeechEntity?

    @Parameter(title: "Voice", description: "The voice to render with, by name. Defaults to the app's selected voice.")
    var voice: VoiceEntity?

    @Parameter(title: "Rate", description: "Reading rate multiplier from 0.5 to 2.0.", default: 1.0)
    var rate: Double

    static var parameterSummary: some ParameterSummary {
        Summary("Render \(\.$text) \(\.$speech) to audio with \(\.$voice) at \(\.$rate)x")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog {
        // Audio export mirrors the in-app share/export feature, which is Premium.
        guard EntitlementManager.userDefaults.bool(forKey: "hasPremium") else {
            throw MiSpeaksIntentError.premiumRequired(feature: String(localized: "Audio export"))
        }

        var content = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if content.isEmpty, let speech {
            content = speech.text() ?? ""
        }
        guard !content.isEmpty else {
            throw MiSpeaksIntentError.invalidValue(reason: String(localized: "Provide text or a saved speech to render."))
        }

        let file = try await RenderSupport.renderToFile(
            content: content,
            voice: voice,
            rate: Float(rate),
            filenameHint: speech?.title ?? "Rendered Speech"
        )
        return .result(value: file, dialog: "Rendered \(content.count) characters to audio.")
    }
}

struct ExportSpeechSectionIntent: AppIntent {
    static let title: LocalizedStringResource = "Export Speech Section"
    static let description = IntentDescription(
        "Renders a sentence range of a saved speech to an audio file. Sentence numbers match the reader.",
        categoryName: "Audio"
    )

    @Parameter(title: "Speech")
    var speech: SpeechEntity

    @Parameter(title: "First Sentence", description: "1-based index of the first sentence to include.", default: 1)
    var startSentence: Int

    @Parameter(title: "Last Sentence", description: "1-based index of the last sentence to include. Leave empty for the end of the speech.")
    var endSentence: Int?

    @Parameter(title: "Voice", description: "The voice to render with, by name. Defaults to the app's selected voice.")
    var voice: VoiceEntity?

    @Parameter(title: "Rate", description: "Reading rate multiplier from 0.5 to 2.0.", default: 1.0)
    var rate: Double

    static var parameterSummary: some ParameterSummary {
        Summary("Export sentences \(\.$startSentence) to \(\.$endSentence) of \(\.$speech) with \(\.$voice)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog {
        guard EntitlementManager.userDefaults.bool(forKey: "hasPremium") else {
            throw MiSpeaksIntentError.premiumRequired(feature: String(localized: "Audio export"))
        }

        guard let fullText = speech.text(), !fullText.isEmpty else {
            throw MiSpeaksIntentError.speechNotFound
        }

        let content = try RenderSupport.sectionText(
            of: fullText,
            startSentence: startSentence,
            endSentence: endSentence
        )

        let file = try await RenderSupport.renderToFile(
            content: content,
            voice: voice,
            rate: Float(rate),
            filenameHint: "\(speech.title) (\(startSentence)-\(endSentence.map(String.init) ?? "end"))"
        )
        return .result(value: file, dialog: "Exported the selected sentences to audio.")
    }
}

enum RenderSupport {
    /// Slice a speech by 1-based sentence indices using the same parser as
    /// the reader, so "sentence 12" here is sentence 12 on screen.
    static func sectionText(of fullText: String, startSentence: Int, endSentence: Int?) throws -> String {
        let sentences = SentenceParser.parse(fullText)
        guard !sentences.isEmpty else {
            throw MiSpeaksIntentError.invalidValue(reason: String(localized: "That speech has no sentences to export."))
        }
        guard startSentence >= 1, startSentence <= sentences.count else {
            throw MiSpeaksIntentError.invalidValue(
                reason: "First sentence must be between 1 and \(sentences.count)."
            )
        }
        let end = endSentence ?? sentences.count
        guard end >= startSentence, end <= sentences.count else {
            throw MiSpeaksIntentError.invalidValue(
                reason: "Last sentence must be between \(startSentence) and \(sentences.count)."
            )
        }
        return sentences[(startSentence - 1)..<end].map { $0.text }.joined(separator: " ")
    }

    /// Resolve the voice (entity → installed voice → app's selected voice)
    /// and render to a CAF file off the main thread.
    static func renderToFile(
        content: String,
        voice: VoiceEntity?,
        rate: Float,
        filenameHint: String
    ) async throws -> IntentFile {
        let avVoice: AVSpeechSynthesisVoice?
        if let voice {
            guard let resolved = voice.avVoice() else {
                throw MiSpeaksIntentError.voiceNotInstalled
            }
            avVoice = resolved
        } else {
            // Fall back to the app's selected voice name, if any.
            let selectedName = currentSelectedVoiceName()
            avVoice = AVSpeechSynthesisVoice.speechVoices().first { $0.name == selectedName }
        }

        let url = TTSRenderer.temporaryOutputURL()
        let renderer = TTSRenderer()
        try await Task.detached(priority: .userInitiated) {
            try renderer.render(text: content, voice: avVoice, rate: rate, to: url)
        }.value

        let data = try Data(contentsOf: url)
        try? FileManager.default.removeItem(at: url)
        let safeName = filenameHint
            .replacingOccurrences(of: "/", with: "-")
            .prefix(40)
        return IntentFile(data: data, filename: "\(safeName).caf", type: UTType("com.apple.coreaudio-format") ?? .audio)
    }
}
