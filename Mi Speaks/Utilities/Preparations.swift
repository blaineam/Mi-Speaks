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
        if file.startAccessingSecurityScopedResource(), let pdf = PDFDocument(url: file) {
            let pageCount = pdf.pageCount
            let documentContent = NSMutableAttributedString()
            for i in 0 ..< pageCount {
                guard let page = pdf.page(at: i) else { continue }
                guard let pageContent = page.attributedString else { continue }
                documentContent.append(pageContent)
            }
            file.stopAccessingSecurityScopedResource()
            return documentContent.string
        }
        file.stopAccessingSecurityScopedResource()
        return ""
    }
    
    internal func batch(_ batch: [URL], completion: @escaping (_ text: String) -> ()) {
        Task {
            var speech = ""
            for url in batch {
                if url.pathExtension.lowercased() == "pdf" {
                    speech += pdf(file: url)
                    continue
                }
                await withCheckedContinuation { continuation in
                    Swift.print("url: \(url.absoluteString)")
                    guard url.startAccessingSecurityScopedResource() else {
                        Swift.print("prohibited url")
                        continuation.resume()
                        return
                    }
                    guard let data = try? Data(contentsOf: url) else {
                        Swift.print("no data")
                        continuation.resume()
                        return
                    }
                    if let uiImage = UIImage(data: data), let cgimage = uiImage.cgImage {
                        Swift.print("Image Found")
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
            try? handler.perform([VNRecognizeTextRequest { request, error in
                guard let observations = request.results as? [VNRecognizedTextObservation] else {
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
            }])
        }
    }
}
