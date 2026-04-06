//
//  EntitlementManager.swift
//  Step10
//
//  Created by Josh Holtz on 9/19/22.
//

import SwiftUI
import StoreKit

class EntitlementManager: ObservableObject {
    static let userDefaults = UserDefaults(suiteName: "group.com.blaineam.Mi-Speaks")!

    @AppStorage("hasPremium", store: userDefaults)
    var hasPremium: Bool = false

    /// Verify entitlements directly against StoreKit's Transaction.currentEntitlements.
    /// Call this at app launch and before gating premium features to ensure
    /// the cached hasPremium bool hasn't been tampered with.
    func verifyEntitlements() async {
        var foundActiveEntitlement = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               transaction.revocationDate == nil {
                foundActiveEntitlement = true
                break
            }
        }
        await MainActor.run {
            self.hasPremium = foundActiveEntitlement
        }
    }
}
