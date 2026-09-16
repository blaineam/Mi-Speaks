//
//  Preparations.swift
//  Mi Speaks
//
//  Created by Blaine Miller on 7/16/23.
//

import UIKit
import PDFKit
import PhotosUI
import SwiftUI
import Vision

/// Stateless: a namespace of extraction helpers with no stored properties,
/// so it is safe to capture in the `Task` that `batch` starts.
internal final class Preparations: NSObject, Sendable {
    override init() {
        super.init();
    }

    /// Text plus structure — pages and chapters — for the page reader.
    ///
    /// The plain `pdf(file:)` below is kept for callers that only want text
    /// (the share extension and intents), and now goes through the same
    /// extractor so page boundaries are separated identically.
    internal func pdfImport(file: URL) -> PDFImporter.Result? {
        pdfImportWithBytes(file: file)?.result
    }

    /// The import PLUS the file's bytes, read while the security scope is still
    /// held.
    ///
    /// The picked URL is security-scoped and stops being readable the moment
    /// access is released — which `pdfImport` did before returning. So
    /// `PDFStore.save(source:…)`, called afterwards, was copying a file it
    /// could no longer read: the copy threw, the call site swallowed it with
    /// `try?`, and the document was never stored. Page view then turned on
    /// pointing at a file that did not exist and rendered a black page.
    ///
    /// Reading the bytes here, inside the same scope as the parse, is what
    /// makes storing the document actually work.
    internal func pdfImportWithBytes(file: URL) -> (result: PDFImporter.Result, data: Data)? {
        // A picked file needs its security scope; a file already in our own
        // containers (a PDF shared from another app) has none and needs none,
        // so a refused scope is not a failure.
        let didAccess = file.startAccessingSecurityScopedResource()
        defer { if didAccess { file.stopAccessingSecurityScopedResource() } }
        guard let document = PDFDocument(url: file),
              let result = PDFImporter.load(document),
              let data = try? Data(contentsOf: file)
        else { return nil }
        return (result, data)
    }

    internal func pdf(file: URL) -> String {
        let didAccess = file.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                file.stopAccessingSecurityScopedResource()
            }
        }

        guard didAccess, let pdf = PDFDocument(url: file) else {
            return ""
        }

        // One extractor for both paths: the old inline loop concatenated
        // pages with no separator, which ran the last word of one page into
        // the first word of the next.
        return PDFImporter.load(pdf)?.text ?? ""
    }

    internal func batch(_ batch: [URL], completion: @escaping @Sendable (_ text: String) -> ()) {
        Task {
            var speech = ""
            for url in batch {
                // Only allow file:// URLs — reject http/https/ftp/custom schemes to prevent SSRF
                guard url.isFileURL else {
                    Swift.print("Rejected non-file URL: \(url.scheme ?? "unknown")")
                    continue
                }

                if url.pathExtension.lowercased() == "pdf" {
                    speech += pdf(file: url)
                    continue
                }
                // Carry the OCR result out through the continuation rather than
                // mutating `speech` from inside the (now @Sendable) callback.
                let recognized: String = await withCheckedContinuation { continuation in
                    let didAccess = url.startAccessingSecurityScopedResource()
                    guard didAccess else {
                        Swift.print("prohibited url")
                        continuation.resume(returning: "")
                        return
                    }
                    // Use defer to guarantee resource is released on all code paths
                    defer {
                        url.stopAccessingSecurityScopedResource()
                    }
                    guard let data = try? Data(contentsOf: url) else {
                        Swift.print("no data")
                        continuation.resume(returning: "")
                        return
                    }
                    if let uiImage = UIImage(data: data), let cgimage = uiImage.cgImage {
                        image(cgimage) { text in
                            continuation.resume(returning: text)
                        }
                    } else {
                        continuation.resume(returning: "")
                    }
                }
                speech += recognized
            }
            completion(speech)
        }
    }

    internal func image(_ image:CGImage, completion: @escaping @Sendable (_ text: String) -> ()) {
        DispatchQueue.global(qos: .userInitiated).async {
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            let request = VNRecognizeTextRequest { request, error in
                guard let observations = request.results as? [VNRecognizedTextObservation] else {
                    // Always complete, even with no recognized text, so
                    // callers awaiting a continuation never hang.
                    completion("")
                    return
                }

                var result = ""
                for observation in observations {
                    guard let bestCandidate = observation.topCandidates(1).first else {
                        continue
                    }

                    result += " " + bestCandidate.string
                }
                completion(result)
            }
            do {
                try handler.perform([request])
            } catch {
                Swift.print("OCR failed: \(error)")
                completion("")
            }
        }
    }
}
