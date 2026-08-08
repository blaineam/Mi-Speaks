//
//  ImportContentIntent.swift
//  Mi Speaks
//
//  Imports text, a text/PDF file, or an image (OCR via Vision) into the
//  saved speeches library and returns the new SpeechEntity for chaining.
//

import AppIntents
import Foundation
import PDFKit
import UIKit
import UniformTypeIdentifiers

struct ImportContentIntent: AppIntent {
    static let title: LocalizedStringResource = "Import Content"
    static let description = IntentDescription(
        "Saves text, a text or PDF file, or a photo of text (using OCR) as a new speech.",
        categoryName: "Library"
    )

    @Parameter(title: "Text", description: "Text to import directly.")
    var text: String?

    @Parameter(
        title: "File",
        description: "A plain-text file, PDF, or image of text to import.",
        supportedContentTypes: [.plainText, .utf8PlainText, .pdf, .image]
    )
    var file: IntentFile?

    static var parameterSummary: some ParameterSummary {
        Summary("Import \(\.$text) \(\.$file) into Mi Speaks")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<SpeechEntity> & ProvidesDialog {
        // Saving to the speeches library is a Premium feature (matches the
        // in-app gate on the saved speeches list).
        guard EntitlementManager.userDefaults.bool(forKey: "hasPremium") else {
            throw MiSpeaksIntentError.premiumRequired(feature: String(localized: "Saving speeches"))
        }

        let directText = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let content: String
        if !directText.isEmpty {
            content = directText
        } else if let file {
            content = try await Self.extractText(from: file)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            content = ""
        }

        guard !content.isEmpty else {
            throw MiSpeaksIntentError.invalidValue(reason: String(localized: "Provide text or a file containing text to import."))
        }

        let newSpeech = await MainActor.run {
            SpeechesManager.shared.add(speech: content)
        }
        let entity = SpeechEntity.from(newSpeech)
        return .result(value: entity, dialog: "Imported \(content.count) characters.")
    }

    /// Extracts plain text from a file: PDF via PDFKit, image via Vision OCR,
    /// everything else treated as UTF-8 text.
    static func extractText(from file: IntentFile) async throws -> String {
        let type = file.type ?? UTType(filenameExtension: (file.filename as NSString).pathExtension) ?? .plainText
        let data = try await file.data(contentType: type)

        if type.conforms(to: .pdf) {
            guard let pdf = PDFDocument(data: data) else {
                throw MiSpeaksIntentError.invalidValue(reason: String(localized: "Could not read that PDF."))
            }
            let documentContent = NSMutableAttributedString()
            for i in 0..<pdf.pageCount {
                guard let page = pdf.page(at: i), let pageContent = page.attributedString else { continue }
                documentContent.append(pageContent)
            }
            return documentContent.string
        }

        if type.conforms(to: .image) {
            guard let uiImage = UIImage(data: data), let cgImage = uiImage.cgImage else {
                throw MiSpeaksIntentError.invalidValue(reason: String(localized: "Could not read that image."))
            }
            return await withCheckedContinuation { continuation in
                Preparations().image(cgImage) { recognized in
                    continuation.resume(returning: recognized)
                }
            }
        }

        guard let string = String(data: data, encoding: .utf8) else {
            throw MiSpeaksIntentError.invalidValue(reason: String(localized: "That file is not readable text."))
        }
        return string
    }
}
