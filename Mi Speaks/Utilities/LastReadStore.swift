//
//  LastReadStore.swift
//  Mi Speaks
//
//  App-group bridge between the app and the "Resume Reading" widget:
//  the app records the most recently read speech + progress here, and the
//  widget renders it with a deep link back into playback.
//

import Foundation

struct LastReadInfo: Codable, Equatable {
    var speechID: UUID
    var title: String
    var progressPercentage: Int
    var updatedAt: Date
}

enum LastReadStore {
    static let appGroupID = "group.com.blaineam.Mi-Speaks"
    static let key = "MiSpeaks.LastRead"

    static func defaults() -> UserDefaults? {
        return UserDefaults(suiteName: appGroupID)
    }

    static func save(_ info: LastReadInfo, to defaults: UserDefaults? = nil) {
        guard let store = defaults ?? self.defaults(),
              let data = try? JSONEncoder().encode(info) else { return }
        store.set(data, forKey: key)
    }

    static func load(from defaults: UserDefaults? = nil) -> LastReadInfo? {
        guard let store = defaults ?? self.defaults(),
              let data = store.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(LastReadInfo.self, from: data)
    }

    static func clear(in defaults: UserDefaults? = nil) {
        (defaults ?? self.defaults())?.removeObject(forKey: key)
    }
}
