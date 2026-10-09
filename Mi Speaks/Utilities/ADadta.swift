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
    nonisolated(unsafe) static let shared: ADadta = {
        #if DEBUG
        // UI tests: a temp folder, and none of the migrations below — they
        // MOVE files, which must never happen to a real library.
        if UITestMode.isActive {
            return ADadta(destination: UITestMode.documentsDirectory, migratesLegacyFiles: false)
        }
        #endif
        return ADadta(destination: FileManager.default.url(forUbiquityContainerIdentifier: nil)?.appending(path: "Mi Speaks Documents") ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0])
    }()

    private var Destination: URL
    init(destination: URL, migratesLegacyFiles: Bool = true) {
        Destination = destination

        // Ensure destination directory exists
        try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        guard migratesLegacyFiles else { return }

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

    /// Sanitize a storage key to prevent path traversal attacks.
    /// Only allows alphanumeric characters, hyphens, and underscores.
    private func sanitizedKey(_ key: String) -> String? {
        let sanitized = key.replacingOccurrences(of: "[^a-zA-Z0-9_\\-]", with: "", options: .regularExpression)
        guard !sanitized.isEmpty else { return nil }
        return sanitized
    }

    private func fileURL(forKey key: String) -> URL? {
        guard let safe = sanitizedKey(key) else { return nil }
        return Destination.appendingPathComponent(safe + ".plist")
    }

    func getAll() -> [String: [Any]?]?  {
        do {
            let items = try FileManager.default.contentsOfDirectory(at: self.Destination, includingPropertiesForKeys: nil)
            var output: [String: [Any]?] = [:]
            for item in items {
                guard item.pathExtension == "plist" else { continue }
                if let data = try? Data(contentsOf: item),
                   let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [Any] {
                    output[item.lastPathComponent] = plist
                } else {
                    output[item.lastPathComponent] = nil
                }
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
        guard let url = fileURL(forKey: key) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private func storeValue(_ key: String, _ value: [Any]) {
        guard let url = fileURL(forKey: key) else { return }
        if let data = try? PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private func getValue(_ key: String) -> [Any]? {
        guard let url = fileURL(forKey: key),
              FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [Any] else {
            return nil
        }
        return plist
    }
}
