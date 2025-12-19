//
//  Mi_SpeaksApp.swift
//  Mi Speaks
//
//  Created by Blaine Miller on 7/15/23.
//

import SwiftUI
import StoreKit

@main
struct MiSpeaksApp: App {
    
    @StateObject
    private var entitlementManager: EntitlementManager

    @StateObject
    private var purchaseManager: PurchaseManager
    
    @StateObject
    private var speechesManager: SpeechesManager

    init() {
        let entitlementManager = EntitlementManager()
        let purchaseManager = PurchaseManager(entitlementManager: entitlementManager)
        let speechesManager = SpeechesManager()
        self._entitlementManager = StateObject(wrappedValue: entitlementManager)
        self._purchaseManager = StateObject(wrappedValue: purchaseManager)
        self._speechesManager = StateObject(wrappedValue: speechesManager)

        // Track app launch for rating prompt
        AppStoreRatingManager.shared.incrementLaunchCount()
    }

    
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(entitlementManager)
                .environmentObject(purchaseManager)
                .environmentObject(speechesManager)
                .task {
                    await purchaseManager.updatePurchasedProducts()
                }
        }
    }
}
