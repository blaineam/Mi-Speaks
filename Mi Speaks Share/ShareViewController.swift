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
        for itemProvider in itemProviders {
            if itemProvider.hasItemConformingToTypeIdentifier(UTType.text.identifier) {
                itemProvider.loadItem(forTypeIdentifier: UTType.text.identifier) { item, _ in
                    iteration += 1
                    if let string = (item as! NSString).utf8String {
                        print("speech: \(string)")
                        self.finishSharing(urls: nil, speech: String(utf8String: string), iteration: iteration, count: itemProviders.count)
                    }
                }
            } else if itemProvider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) {
                itemProvider.loadItem(forTypeIdentifier: UTType.pdf.identifier) { item, _ in
                    iteration += 1
                    if let url = (item as! NSURL).absoluteURL{
                        print("url: \(url)")
                        urls.append(url)
                        self.finishSharing(urls: urls, speech: nil, iteration: iteration, count: itemProviders.count)
                    }
                }
            } else if itemProvider.hasItemConformingToTypeIdentifier(UTType.png.identifier) {
                itemProvider.loadItem(forTypeIdentifier: UTType.png.identifier) { item, _ in
                    iteration += 1
                    if let url = (item as! NSURL).absoluteURL{
                        print("url: \(url)")
                        urls.append(url)
                        self.finishSharing(urls: urls, speech: nil, iteration: iteration, count: itemProviders.count)
                    }
                }
            } else if itemProvider.hasItemConformingToTypeIdentifier(UTType.jpeg.identifier) {
                itemProvider.loadItem(forTypeIdentifier: UTType.jpeg.identifier) { item, _ in
                    iteration += 1
                    if let url = (item as! NSURL).absoluteURL{
                        print("url: \(url)")
                        urls.append(url)
                        self.finishSharing(urls: urls, speech: nil, iteration: iteration, count: itemProviders.count)
                    }
                }
            } else {
                iteration += 1
                self.finishSharing(urls: nil, speech: nil, iteration: iteration, count: itemProviders.count)
            }
        }
    }
    
    func finishSharing(urls: [URL]?, speech: String?, iteration: Int, count: Int) {
        if (iteration < count) {
            return
        }
        
        if speech != nil {
            UserDefaults(suiteName: "group.com.blaineam.Mi-Speaks")?.set(speech,forKey: "Mi-Speaks-New-Speech")
                UserDefaults(suiteName: "group.com.blaineam.Mi-Speaks")?.synchronize()
            
        } else if urls != nil {
            Preparations().batch(urls!) { text in
                UserDefaults(suiteName: "group.com.blaineam.Mi-Speaks")?.set(text,forKey: "Mi-Speaks-New-Speech")
                UserDefaults(suiteName: "group.com.blaineam.Mi-Speaks")?.synchronize()
            }
        }
        
        let alertWindow = UIWindow(frame: UIScreen.main.bounds)

        let alertController = UIAlertController(title: "Completed", message: "Mi Speaks processed your text and it will be available when you open the Mi Speaks App.", preferredStyle: UIAlertController.Style.alert)
        alertController.addAction(UIAlertAction(title: "Close", style: UIAlertAction.Style.cancel, handler: { _ in
            alertWindow.isHidden = true
            
            self.extensionContext!.completeRequest(returningItems: [], completionHandler: nil)
        }))
        
        DispatchQueue.main.async {
            alertWindow.makeKeyAndVisible()
            self.present(alertController, animated: true, completion: nil)
        }
    }
}
