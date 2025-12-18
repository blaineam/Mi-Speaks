//
//  ADadta.swift
//  GPCalc
//
//  Created by Blaine Miller on 10/3/23.
//  Copyright © 2023 Sachin Kesiraju. All rights reserved.
//

import CoreData
import Foundation

class ADadta {
    static let shared = ADadta(destination: FileManager.default.url(forUbiquityContainerIdentifier: nil)?.appending(path: "Mi Speaks Documents") ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0])

    private var Destination: URL
    init(destination: URL) {
        Destination = destination
        
        // Ensure destination directory exists
        try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        
        // Migrate from old local Documents directory
        let legacySpeechDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let legacySpeeches = try? FileManager.default.contentsOfDirectory(atPath: legacySpeechDirectory.path())
        for legacySpeech in legacySpeeches ?? [] {
            if legacySpeech.hasSuffix(".plist") {
                try? FileManager.default.moveItem(at: legacySpeechDirectory.appending(path: legacySpeech) , to: destination.appending(path: legacySpeech))
                Swift.print("Restoring from local: \(legacySpeech)")
            }
        }
        
        // Migrate from old iCloud Documents folder to new Mi Speaks Documents folder
        if let oldICloudDocuments = FileManager.default.url(forUbiquityContainerIdentifier: nil)?.appending(path: "Documents") {
            let oldSpeeches = try? FileManager.default.contentsOfDirectory(atPath: oldICloudDocuments.path())
            for oldSpeech in oldSpeeches ?? [] {
                if oldSpeech.hasSuffix(".plist") {
                    let oldPath = oldICloudDocuments.appending(path: oldSpeech)
                    let newPath = destination.appending(path: oldSpeech)
                    if !FileManager.default.fileExists(atPath: newPath.path()) {
                        try? FileManager.default.moveItem(at: oldPath, to: newPath)
                        Swift.print("Migrating from old iCloud folder: \(oldSpeech)")
                    }
                }
            }
        }
    }
    
    func getAll() -> [String: [Any]?]?  {
        do {
            let items = try FileManager.default.contentsOfDirectory(at: self.Destination, includingPropertiesForKeys: nil)
            var output: [String: [Any]?] = [:]
            for item in items {
                output[item.lastPathComponent] = NSArray(contentsOf: item) as? [Any]
            }
            return output
        } catch {
            Swift.print("Error: \(error)")
            return nil
        }
    }

    func store(_ array: [Any], forKey: String) {
        storeValue(forKey, array)
    }
    
    func store(_ bool: Bool, forKey: String) {
        storeValue(forKey, [bool])
    }
    
    func store(_ string: String, forKey: String) {
        storeValue(forKey, [string])
    }
    
    func store(_ double: Double, forKey: String) {
        storeValue(forKey, [double])
    }
    
    func store(_ int: Int, forKey: String) {
        storeValue(forKey, [int])
    }

    func array(_ key: String) -> [Any]? {
        guard let value = getValue(key) else {
            return nil
        }
        return value
    }
    
    func bool(_ key: String) -> Bool? {
        guard let value = getValue(key) else {
            return nil
        }
        return value.first as? Bool
    }
    
    func string(_ key: String) -> String? {
        guard let value = getValue(key) else {
            return nil
        }
        return value.first as? String
    }
    
    func double(_ key: String) -> Double? {
        guard let value = getValue(key) else {
            return nil
        }
        return value.first as? Double
    }
    
    func int(_ key: String) -> Int? {
        guard let value = getValue(key) else {
            return nil
        }
        return value.first as? Int
    }

    func remove(_ key: String) {
        try? FileManager.default.removeItem(at: Destination.appendingPathComponent(key + ".plist"))
    }
    
    private func storeValue(_ key: String, _ value: [Any]) {
        (value as NSArray).write(to: Destination.appendingPathComponent(key + ".plist"), atomically: true)
    }
    
    private func getValue(_ key: String) -> [Any]? {
        guard FileManager.default.fileExists(atPath: Destination.appendingPathComponent(key + ".plist").path) else {
            return nil
        }
        return (NSArray(contentsOf: Destination.appendingPathComponent(key + ".plist")) as? [Any] ?? nil)
    }
}
