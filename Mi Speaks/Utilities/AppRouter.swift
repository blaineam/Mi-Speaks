//
//  AppRouter.swift
//  Mi Speaks
//
//  Routes deep links (mispeaks://speech/<uuid>?play=1) and Spotlight result
//  taps into the UI: ContentView observes pendingSpeechID and loads that
//  speech ready to play.
//

import Foundation

@MainActor
final class AppRouter: ObservableObject {
    static let shared = AppRouter()

    nonisolated static let scheme = "mispeaks"

    @Published var pendingSpeechID: UUID?
    @Published var pendingAutoplay: Bool = false

    nonisolated static func deepLinkURL(for id: UUID, autoplay: Bool = false) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "speech"
        components.path = "/\(id.uuidString)"
        if autoplay {
            components.queryItems = [URLQueryItem(name: "play", value: "1")]
        }
        return components.url!
    }

    /// Parse a mispeaks:// deep link. Returns the routed speech id, or nil if
    /// the URL is not a speech link — `mispeaks://render?job=` belongs to
    /// AriNarrationBridge and is handled before this is called.
    @discardableResult
    func handle(url: URL) -> UUID? {
        guard url.scheme?.lowercased() == Self.scheme,
              url.host?.lowercased() == "speech" else {
            return nil
        }
        let idString = url.pathComponents.count > 1 ? url.pathComponents[1] : (url.host == "speech" ? url.lastPathComponent : "")
        guard let id = UUID(uuidString: idString) else { return nil }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let autoplay = components?.queryItems?.contains(where: { $0.name == "play" && $0.value == "1" }) ?? false
        route(to: id, autoplay: autoplay)
        return id
    }

    /// Handle a Spotlight (CSSearchableItem) activation. The unique
    /// identifier is the speech UUID string.
    @discardableResult
    func handleSpotlight(identifier: String) -> UUID? {
        guard let id = UUID(uuidString: identifier) else { return nil }
        route(to: id, autoplay: false)
        return id
    }

    func route(to id: UUID, autoplay: Bool) {
        DispatchQueue.main.async {
            self.pendingAutoplay = autoplay
            self.pendingSpeechID = id
        }
    }

    func clearPending() {
        pendingSpeechID = nil
        pendingAutoplay = false
    }
}
