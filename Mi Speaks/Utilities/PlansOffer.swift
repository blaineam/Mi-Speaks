//
//  PlansOffer.swift
//  Mi Speaks
//
//  Shows Premium on its own, rarely, to someone who keeps listening and has bought nothing. The rule is the one the
//  owner's other apps use (SuiteOffer.swift, a copy): the first listen of three minutes or more earns the first offer,
//  three offers in all, weeks apart, a quiet week around a review request, and never when the App Store cannot say
//  whether this person paid. The only moment it may appear is after the library is closed with nothing being read,
//  or when the app comes back to the front after a listen has ended.
//

import SwiftUI

@MainActor
enum PlansOffer {
    /// Listening long enough to count as use.
    nonisolated static let listen: TimeInterval = 180

    static let center = makeCenter()

    private static func makeCenter() -> SuiteOfferCenter {
        let center = SuiteOfferCenter(
            policy: SuiteOfferPolicy(appID: "Mi_Speaks", rules: .utility),
            productIDs: ["Mi_Speaks.Premium_Monthly", "Mi_Speaks.Premium_Yearly", "Mi_Speaks.Premium_Lifetime"],
            ownership: { await .check(alreadyPaid: EntitlementManager.userDefaults.bool(forKey: "hasPremium")) })
        center.isEnabled = !ScreenshotMode.isActive && NSClassFromString("XCTestCase") == nil
        #if DEBUG
        if UITestMode.isActive { center.isEnabled = false }
        #endif
        return center
    }

    /// A listen ended, by itself or by the stop button.
    static func listened(for seconds: TimeInterval) {
        if seconds >= listen { center.finishedSomething() }
    }
}

/// Times one listen from start to end. Reading is spoken sentence by sentence, so the synthesizer's own start and
/// finish calls describe a sentence of a few seconds, and Studio voices never make them; the speaking state is the
/// one thing every voice drives.
struct ListenClock {
    private var startedAt: Date?

    /// The length of the listen that just ended, or nil while one is starting, under way or not happening.
    mutating func update(speaking: Bool, at now: Date = Date()) -> TimeInterval? {
        if speaking {
            if startedAt == nil { startedAt = now }
            return nil
        }
        defer { startedAt = nil }
        return startedAt.map { now.timeIntervalSince($0) }
    }
}

/// On the reader: names the calm moments and shows Premium when it is offered.
struct PlansOfferHost: ViewModifier {
    let libraryIsOpen: Bool
    /// Reading aloud, paused or exporting.
    let isBusy: Bool
    let entitlements: EntitlementManager
    let purchases: PurchaseManager
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .onChange(of: libraryIsOpen) { _, open in
                if open { PlansOffer.center.startedSomething() } else if !isBusy { PlansOffer.center.calmMoment() }
            }
            .onChange(of: phase) { _, now in
                if now == .active, !isBusy, !libraryIsOpen { PlansOffer.center.calmMoment() }
            }
            .onChange(of: isBusy) { _, busy in if busy { PlansOffer.center.startedSomething() } }
            .suiteOffer(PlansOffer.center) {
                PremiumView().environmentObject(entitlements).environmentObject(purchases)
            }
    }
}
