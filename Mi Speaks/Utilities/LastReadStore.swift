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
    /// True while the speech is actively being spoken — drives the widget's
    /// read-along face. Optional so snapshots written by older builds (which
    /// never encoded the key) still decode.
    var isPlaying: Bool?
    /// The sentence being spoken right now (read-along); nil when idle or
    /// written by an older build.
    var currentSentence: String?

    init(
        speechID: UUID,
        title: String,
        progressPercentage: Int,
        updatedAt: Date,
        isPlaying: Bool? = nil,
        currentSentence: String? = nil
    ) {
        self.speechID = speechID
        self.title = title
        self.progressPercentage = progressPercentage
        self.updatedAt = updatedAt
        self.isPlaying = isPlaying
        self.currentSentence = currentSentence
    }

    /// The widget's read-along face shows only while audio is really flowing
    /// AND we know what sentence to display.
    var isReadingAlong: Bool {
        return (isPlaying ?? false) && !(currentSentence ?? "").isEmpty
    }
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
