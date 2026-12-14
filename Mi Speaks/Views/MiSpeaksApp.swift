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
        #if DEBUG
        // XCUITest launch mode: isolated, seeded storage and no network or
        // accounts. Before anything below touches a singleton. See UITestMode.
        UITestMode.bootstrap()
        #endif
        let entitlementManager = EntitlementManager()
        // Hosting the unit tests (never in a shipped app, which has no
        // XCTestCase class), the app leaves Transaction.updates to the
        // PurchaseManager under test.
        let purchaseManager = PurchaseManager(
            entitlementManager: entitlementManager,
            observesTransactionUpdates: NSClassFromString("XCTestCase") == nil
        )
        let speechesManager = SpeechesManager.shared
        self._entitlementManager = StateObject(wrappedValue: entitlementManager)
        self._purchaseManager = StateObject(wrappedValue: purchaseManager)
        self._speechesManager = StateObject(wrappedValue: speechesManager)

        // Track app launch for rating prompt
        AppStoreRatingManager.shared.incrementLaunchCount()
    }


    var body: some Scene {
        WindowGroup {
            Group {
                if ScreenshotMode.scene == .paywall {
                    MiSpeaksPaywallSheet()
                } else {
                    ContentView()
                }
            }
                .environmentObject(entitlementManager)
                .environmentObject(purchaseManager)
                .environmentObject(speechesManager)
                .task {
                    await purchaseManager.updatePurchasedProducts()
                }
                .task {
                    // Miller Suite: re-derive Premium whenever the Suite answer changes, then read it.
                    MiSpeaksSuite.shared.reloadPremium = { [purchaseManager] in
                        await purchaseManager.updatePurchasedProducts()
                    }
                    MiSpeaksSuite.shared.start()
                }
                .task {
                    #if DEBUG
                    // No App Group publishing and no Watch session in UI tests.
                    if UITestMode.isActive { return }
                    #endif
                    // So Ari can list the voices this device actually has.
                    AriNarrationBridge.publishVoices()
                    // Prepared Studio documents follow the user to the watch.
                    WatchStudioSync.shared.activate {
                        let speeches = DispatchQueue.main.sync {
                            MainActor.assumeIsolated { SpeechesManager.shared.speeches }
                        }
                        return speeches.compactMap { speech in
                            guard let text = ADadta.shared.string("Mi-Speaks-Speech-" + speech.id.uuidString),
                                  !text.isEmpty else { return nil }
                            return (speech.id, text)
                        }
                    }
                    #if DEBUG
                    // Gated re-render of the website's voice samples; see
                    // WebsiteSampleRenderer. No-op without the launch argument.
                    WebsiteSampleRenderer.runIfRequested()
                    #endif
                }
                .onOpenURL { url in
                    // Ari's narration requests come in on the same scheme.
                    // Tried first because a render link is not a speech link and
                    // the router would otherwise drop it silently.
                    guard !AriNarrationBridge.handle(url: url) else { return }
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
