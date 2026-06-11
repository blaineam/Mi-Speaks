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

internal class Preparations: NSObject {
    override init() {
        super.init();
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

        let pageCount = pdf.pageCount
        let documentContent = NSMutableAttributedString()
        for i in 0 ..< pageCount {
            guard let page = pdf.page(at: i) else { continue }
            guard let pageContent = page.attributedString else { continue }
            documentContent.append(pageContent)
        }
        return documentContent.string
    }

    internal func batch(_ batch: [URL], completion: @escaping (_ text: String) -> ()) {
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
                await withCheckedContinuation { continuation in
                    let didAccess = url.startAccessingSecurityScopedResource()
                    guard didAccess else {
                        Swift.print("prohibited url")
                        continuation.resume()
                        return
                    }
                    // Use defer to guarantee resource is released on all code paths
                    defer {
                        url.stopAccessingSecurityScopedResource()
                    }
                    guard let data = try? Data(contentsOf: url) else {
                        Swift.print("no data")
                        continuation.resume()
                        return
                    }
                    if let uiImage = UIImage(data: data), let cgimage = uiImage.cgImage {
                        image(cgimage) { text in
                            speech += text
                            continuation.resume()
                        }
                    } else {
                        continuation.resume()
                    }
                }
            }
            completion(speech)
        }
    }

    internal func image(_ image:CGImage, completion: @escaping (_ text: String) -> ()) {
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
