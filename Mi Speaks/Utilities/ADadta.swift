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
    static let shared = ADadta(destination: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0])

    private var Destination: URL
    init(destination: URL) {
        Destination = destination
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
