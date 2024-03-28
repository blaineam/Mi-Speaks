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
        Task {
            var urls: [URL] = []
            var speech: String?
            for item in extensionContext!.inputItems as! [NSExtensionItem] {
                await withCheckedContinuation { continuation in
                    Task {
                        if let attachments = item.attachments {
                            for itemProvider in attachments {
                                await withCheckedContinuation { continuationInner in
                                    Task {
                                        if itemProvider.hasItemConformingToTypeIdentifier(UTType.text.identifier) {
                                             let item = try? await itemProvider.loadItem(forTypeIdentifier: UTType.text.identifier)
                                            if let string = (item as! NSString).utf8String{
                                                print("speech: \(string)")
                                                speech = String(utf8String: string)
                                            }
                                            continuationInner.resume()
                                        } else
                                        if itemProvider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) {
                                             let item = try? await itemProvider.loadItem(forTypeIdentifier: UTType.pdf.identifier)
                                            if let url = (item as! NSURL).absoluteURL{
                                                print("url: \(url)")
                                                urls.append(url)
                                            }
                                            continuationInner.resume()
                                        } else if itemProvider.hasItemConformingToTypeIdentifier(UTType.png.identifier) {
                                            let item = try? await itemProvider.loadItem(forTypeIdentifier: UTType.png.identifier)
                                           if let url = (item as! NSURL).absoluteURL{
                                               print("url: \(url)")
                                               urls.append(url)
                                           }
                                           continuationInner.resume()
                                       }else if itemProvider.hasItemConformingToTypeIdentifier(UTType.jpeg.identifier) {
                                           let item = try? await itemProvider.loadItem(forTypeIdentifier: UTType.jpeg.identifier)
                                          if let url = (item as! NSURL).absoluteURL {
                                              print("url: \(url)")
                                              urls.append(url)
                                          }
                                          continuationInner.resume()
                                      }  else {
                                           continuationInner.resume()
                                       }
                                    }
                                }
                            }
                            continuation.resume()
                        } else {
                            continuation.resume()
                        }
                    }
                }
            }
            if speech != nil {
                UserDefaults(suiteName: "group.com.blaineam.Mi-Speaks")?.set(speech,forKey: "Mi-Speaks-New-Speech")
                    UserDefaults(suiteName: "group.com.blaineam.Mi-Speaks")?.synchronize()
                self.finishSharing()
                
            } else {
                Preparations().batch(urls) { text in
                    UserDefaults(suiteName: "group.com.blaineam.Mi-Speaks")?.set(text,forKey: "Mi-Speaks-New-Speech")
                    UserDefaults(suiteName: "group.com.blaineam.Mi-Speaks")?.synchronize()
                    self.finishSharing()
                }
            }
            
        }
    }
    
    func finishSharing() {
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
