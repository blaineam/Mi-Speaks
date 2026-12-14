//
//  EntitlementManager.swift
//  Step10
//
//  Created by Josh Holtz on 9/19/22.
//

import SwiftUI
import StoreKit

@MainActor
class EntitlementManager: ObservableObject {
    nonisolated(unsafe) static let userDefaults: UserDefaults = {
        #if DEBUG
        if UITestMode.isActive { return UITestMode.defaults }
        #endif
        return UserDefaults(suiteName: "group.com.blaineam.Mi-Speaks")!
    }()

    @AppStorage("hasPremium", store: userDefaults)
    var hasPremium: Bool = false

    /// Verify entitlements directly against StoreKit's Transaction.currentEntitlements.
    /// Call this at app launch and before gating premium features to ensure
    /// the cached hasPremium bool hasn't been tampered with.
    func verifyEntitlements() async {
        #if DEBUG
        // UI tests: the staged entitlement is the answer; StoreKit is never asked.
        if UITestMode.isActive {
            self.hasPremium = UITestMode.grantsPremium
            return
        }
        #endif
        // Gated App Store screenshot flow: keep the staged entitlement rather
        // than clearing it from a simulator with no purchases. Simulator-only
        // — see ScreenshotMode.grantsPremium.
        if ScreenshotMode.grantsPremium {
            self.hasPremium = true
            return
        }
        var foundActive = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               transaction.revocationDate == nil {
                foundActive = true
                break
            }
        }
        // A Miller Suite / Ultimate subscription that covers Mi Speaks also grants Premium (see MiSpeaksSuite).
        let isActive = foundActive || MiSpeaksSuite.cachedCovers
        self.hasPremium = isActive
    }
}

/// What a non-subscriber gets. One place, so the paywall copy, the gates and
/// the tests can never drift apart.
///
/// History worth keeping: free used to be capped at **255 characters** of
/// text, applied by truncating imports and pastes on the way in. It converted
/// nobody — a 255-character cap means a PDF book arrives as two sentences and
/// the paywall fires before the app has demonstrated anything at all. Free is
/// now unlimited in length; Premium sells the library, export and speed
/// instead of selling the ability to read a document at all.
enum FreeTier {

    /// Saved speeches a non-subscriber may keep, each with its own resume
    /// position. Enough to live in the app — a book, an article, a document —
    /// and few enough that a real library is worth paying for.
    static let savedSpeechLimit = 3

    /// Whether another speech can be saved. Premium is unlimited.
    static func canSaveSpeech(currentCount: Int, hasPremium: Bool) -> Bool {
        if hasPremium { return true }
        return currentCount < savedSpeechLimit
    }

    /// Remaining free slots, for the "2 of 3 saved" footer. Zero once full.
    static func remainingSpeechSlots(currentCount: Int, hasPremium: Bool) -> Int? {
        if hasPremium { return nil }
        return max(0, savedSpeechLimit - currentCount)
    }
}
