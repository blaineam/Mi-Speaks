//
//  WatchStudioReceiver.swift
//  Mi Speaks Watch
//
//  Takes in the Studio audio the phone sends (see WatchStudioSync on iOS) and
//  tells the phone what it holds.
//

import Foundation
import os
import WatchConnectivity

private let studioLog = Logger(subsystem: "com.blaineam.Mi-Speaks.watch", category: "studio")

extension Notification.Name {
    /// Posted on the main queue when the set of held Studio packs changes.
    static let studioPacksDidChange = Notification.Name("MiSpeaks.studioPacksDidChange")
}

final class WatchStudioReceiver: NSObject, @unchecked Sendable {

    static let shared = WatchStudioReceiver()

    private let library: StudioPackLibrary
    private let queue = DispatchQueue(label: "com.blaineam.MiSpeaks.WatchStudioReceiver", qos: .utility)
    private let defaults = UserDefaults.standard
    private static let evictedKey = "MiSpeaks.StudioPacks.evicted"

    init(library: StudioPackLibrary = .shared) {
        self.library = library
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Forget packs for speeches that were deleted on the phone.
    func keepOnly(_ liveIDs: Set<UUID>) {
        // An empty list is more likely a library that hasn't loaded yet than
        // a user who deleted everything.
        guard !liveIDs.isEmpty else { return }
        queue.async {
            let before = self.library.held().count
            self.library.prune(keeping: liveIDs)
            if self.library.held().count != before { self.changed() }
        }
    }

    /// Remove a document's Studio audio, from the watch's own controls. The
    /// phone is told not to send it back on its own.
    func removeLocally(_ speechID: UUID) {
        queue.async { self.remove(speechID) }
    }

    // MARK: - Internals

    private func remove(_ speechID: UUID) {
        if let fingerprint = library.remove(speechID) {
            evicted += [fingerprint]
        }
        changed()
    }

    private func handle(userInfo: [String: Any]) {
        if userInfo[StudioPack.Transfer.removeAll] as? Bool == true {
            // Asked for by the user on the phone, which excludes each document
            // itself; the evicted list isn't needed for these.
            for id in library.held().keys { library.remove(id) }
            changed()
        } else if let raw = userInfo[StudioPack.Transfer.remove] as? String, let id = UUID(uuidString: raw) {
            library.remove(id)
            changed()
        }
    }

    private var evicted: [String] {
        get { defaults.stringArray(forKey: Self.evictedKey) ?? [] }
        // Bounded: only recent evictions matter, and the context is small.
        set { defaults.set(Array(newValue.suffix(200)), forKey: Self.evictedKey) }
    }

    private func install(_ file: WCSessionFile) {
        let metadata = file.metadata
        guard metadata?[StudioPack.Transfer.kind] as? String == StudioPack.Transfer.studioPack else { return }
        do {
            // Synchronous: WatchConnectivity deletes the file when this returns.
            let stored = try library.install(packAt: file.fileURL)
            var evicted = self.evicted
            evicted.removeAll { $0 == stored.fingerprint }
            evicted += library.prune(keeping: nil)
            self.evicted = evicted
            studioLog.log(
                "studio pack installed: \(stored.clips.count, privacy: .public) clips, \(stored.bytes, privacy: .public) bytes"
            )
        } catch {
            studioLog.error("studio pack install failed: \(String(describing: error), privacy: .public)")
        }
        changed()
    }

    private func changed() {
        report()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .studioPacksDidChange, object: nil)
        }
    }

    /// Tell the phone what is here, so it sends what is missing and nothing
    /// else.
    private func report() {
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        var held: [String: String] = [:]
        var voices: [String: String] = [:]
        var bytes: [String: Int] = [:]
        for (id, detail) in library.details() {
            held[id.uuidString] = detail.fingerprint
            voices[id.uuidString] = detail.voiceName
            bytes[id.uuidString] = detail.bytes
        }
        do {
            try session.updateApplicationContext([
                StudioPack.Transfer.held: held,
                StudioPack.Transfer.voices: voices,
                StudioPack.Transfer.bytes: bytes,
                StudioPack.Transfer.evicted: evicted,
                StudioPack.Transfer.reportedAt: Date().timeIntervalSince1970,
            ])
        } catch {
            studioLog.error("studio pack report failed: \(String(describing: error), privacy: .public)")
        }
    }
}

extension WatchStudioReceiver: WCSessionDelegate {

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        guard activationState == .activated else { return }
        queue.async { self.report() }
    }

    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        queue.sync { self.install(file) }
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        let request = (
            removeAll: userInfo[StudioPack.Transfer.removeAll] as? Bool ?? false,
            remove: userInfo[StudioPack.Transfer.remove] as? String
        )
        queue.async {
            var info: [String: Any] = [:]
            if request.removeAll { info[StudioPack.Transfer.removeAll] = true }
            if let remove = request.remove { info[StudioPack.Transfer.remove] = remove }
            self.handle(userInfo: info)
        }
    }
}
