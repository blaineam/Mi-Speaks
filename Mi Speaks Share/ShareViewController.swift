//
//  ShareViewController.swift
//  Mi Speaks Share
//
//  Created by Blaine Miller on 7/17/23.
//

import UIKit
import SwiftUI
import Social
import UniformTypeIdentifiers

class ShareViewController: UIViewController {
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let itemProviders = extensionContext!.inputItems.map({ item in
            return (item as? NSExtensionItem)?.attachments?.compactMap { $0 }
        }).compactMap{ $0 }.reduce([], +)

        var iteration = 0
        var urls: [URL] = []
        var webURLs: [URL] = []

        for itemProvider in itemProviders {
            if itemProvider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                // Handle URLs (web links)
                itemProvider.loadItem(forTypeIdentifier: UTType.url.identifier) { item, _ in
                    iteration += 1
                    if let url = item as? URL {
                        print("web url: \(url)")
                        webURLs.append(url)
                    }
                    self.finishSharing(fileUrls: nil, webUrls: webURLs, speech: nil, iteration: iteration, count: itemProviders.count)
                }
            } else if itemProvider.hasItemConformingToTypeIdentifier(UTType.text.identifier) {
                itemProvider.loadItem(forTypeIdentifier: UTType.text.identifier) { item, _ in
                    iteration += 1
                    var extractedText: String? = nil
                    if let string = (item as! NSString).utf8String {
                        extractedText = String(utf8String: string)
                        print("speech: \(extractedText ?? "")")
                    }
                    self.finishSharing(fileUrls: nil, webUrls: nil, speech: extractedText, iteration: iteration, count: itemProviders.count)
                }
            } else if itemProvider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) {
                itemProvider.loadItem(forTypeIdentifier: UTType.pdf.identifier) { item, _ in
                    iteration += 1
                    if let url = (item as! NSURL).absoluteURL{
                        print("pdf url: \(url)")
                        urls.append(url)
                    }
                    self.finishSharing(fileUrls: urls, webUrls: nil, speech: nil, iteration: iteration, count: itemProviders.count)
                }
            } else if itemProvider.hasItemConformingToTypeIdentifier(UTType.png.identifier) {
                itemProvider.loadItem(forTypeIdentifier: UTType.png.identifier) { item, _ in
                    iteration += 1
                    if let url = (item as! NSURL).absoluteURL{
                        print("image url: \(url)")
                        urls.append(url)
                    }
                    self.finishSharing(fileUrls: urls, webUrls: nil, speech: nil, iteration: iteration, count: itemProviders.count)
                }
            } else if itemProvider.hasItemConformingToTypeIdentifier(UTType.jpeg.identifier) {
                itemProvider.loadItem(forTypeIdentifier: UTType.jpeg.identifier) { item, _ in
                    iteration += 1
                    if let url = (item as! NSURL).absoluteURL{
                        print("image url: \(url)")
                        urls.append(url)
                    }
                    self.finishSharing(fileUrls: urls, webUrls: nil, speech: nil, iteration: iteration, count: itemProviders.count)
                }
            } else {
                iteration += 1
                self.finishSharing(fileUrls: nil, webUrls: nil, speech: nil, iteration: iteration, count: itemProviders.count)
            }
        }
    }

    func finishSharing(fileUrls: [URL]?, webUrls: [URL]?, speech: String?, iteration: Int, count: Int) {
        if (iteration < count) {
            return
        }

        if speech != nil {
            // Direct text - save immediately and show alert
            UserDefaults(suiteName: "group.com.blaineam.Mi-Speaks")?.set(speech, forKey: "Mi-Speaks-New-Speech")
            UserDefaults(suiteName: "group.com.blaineam.Mi-Speaks")?.synchronize()
            self.showCompletionAlert()
        } else if fileUrls != nil {
            // PDFs or images - wait for async processing
            Preparations().batch(fileUrls!) { text in
                UserDefaults(suiteName: "group.com.blaineam.Mi-Speaks")?.set(text, forKey: "Mi-Speaks-New-Speech")
                UserDefaults(suiteName: "group.com.blaineam.Mi-Speaks")?.synchronize()
                self.showCompletionAlert()
            }
        } else if webUrls != nil {
            // Web URLs - fetch content asynchronously
            self.fetchWebContent(from: webUrls!) { combinedText in
                UserDefaults(suiteName: "group.com.blaineam.Mi-Speaks")?.set(combinedText, forKey: "Mi-Speaks-New-Speech")
                UserDefaults(suiteName: "group.com.blaineam.Mi-Speaks")?.synchronize()
                self.showCompletionAlert()
            }
        } else {
            // No valid content
            self.showCompletionAlert()
        }
    }

    func fetchWebContent(from urls: [URL], completion: @escaping (String) -> Void) {
        var fetchedTexts: [String] = []
        let group = DispatchGroup()

        for url in urls {
            group.enter()
            let task = URLSession.shared.dataTask(with: url) { data, response, error in
                defer { group.leave() }

                if let error = error {
                    print("Error fetching URL \(url): \(error.localizedDescription)")
                    fetchedTexts.append("Error loading \(url.absoluteString): \(error.localizedDescription)")
                    return
                }

                guard let data = data else {
                    print("No data received for URL: \(url)")
                    fetchedTexts.append("Error: No data received from \(url.absoluteString)")
                    return
                }

                // Try to extract text from HTML
                if let htmlString = String(data: data, encoding: .utf8) {
                    let extractedText = self.extractTextFromHTML(htmlString)
                    fetchedTexts.append(extractedText)
                } else {
                    fetchedTexts.append("Error: Could not decode content from \(url.absoluteString)")
                }
            }
            task.resume()
        }

        group.notify(queue: .main) {
            let combinedText = fetchedTexts.joined(separator: "\n\n")
            completion(combinedText)
        }
    }

    func extractTextFromHTML(_ html: String) -> String {
        // Remove script and style tags with their content
        var text = html.replacingOccurrences(of: "<script[^>]*>.*?</script>", with: "", options: .regularExpression, range: nil)
        text = text.replacingOccurrences(of: "<style[^>]*>.*?</style>", with: "", options: .regularExpression, range: nil)

        // Remove HTML tags
        text = text.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression, range: nil)

        // Decode HTML entities
        text = text.replacingOccurrences(of: "&nbsp;", with: " ")
        text = text.replacingOccurrences(of: "&amp;", with: "&")
        text = text.replacingOccurrences(of: "&lt;", with: "<")
        text = text.replacingOccurrences(of: "&gt;", with: ">")
        text = text.replacingOccurrences(of: "&quot;", with: "\"")
        text = text.replacingOccurrences(of: "&#39;", with: "'")

        // Clean up whitespace
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression, range: nil)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        return text
    }

    func showCompletionAlert() {
        DispatchQueue.main.async {
            let alertWindow = UIWindow(frame: UIScreen.main.bounds)

            let alertController = UIAlertController(
                title: "Completed",
                message: "Mi Speaks processed your content and it will be available when you open the Mi Speaks App.",
                preferredStyle: UIAlertController.Style.alert
            )
            alertController.addAction(UIAlertAction(title: "Close", style: UIAlertAction.Style.cancel, handler: { _ in
                alertWindow.isHidden = true
                self.extensionContext!.completeRequest(returningItems: [], completionHandler: nil)
            }))

            alertWindow.makeKeyAndVisible()
            self.present(alertController, animated: true, completion: nil)
        }
    }
}
