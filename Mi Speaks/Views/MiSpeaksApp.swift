//
//  Mi_SpeaksApp.swift
//  Mi Speaks
//
//  Created by Blaine Miller on 7/15/23.
//

import CoreSpotlight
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
        let speechesManager = SpeechesManager.shared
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
                .task {
                    #if DEBUG
                    // Gated re-render of the website's voice samples; see
                    // WebsiteSampleRenderer. No-op without the launch argument.
                    WebsiteSampleRenderer.runIfRequested()
                    #endif
                }
                .onOpenURL { url in
                    AppRouter.shared.handle(url: url)
                }
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    if let identifier = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String {
                        AppRouter.shared.handleSpotlight(identifier: identifier)
                    }
                }
        }
    }
}
