//
//  MiSpeaksPaywall.swift
//  Mi Speaks
//
//  The plans screen: Premium (monthly, yearly, lifetime), Miller Suite and Ultimate on the shared showcase paywall
//  (what it shows is in MiSpeaksPaywallContent.swift), and the Miller Suite row for someone who already has Premium.
//  Prices never appear here; StoreKit supplies them.
//

import SwiftUI
import MillerSuite

/// The showcase paywall with Mi Speaks' purchases. A purchase or restore re-reads the Suite answer and Premium.
@MainActor
struct MiSpeaksShowcase: View {
    /// Nil closes the screen after a purchase.
    private let onBought: (@MainActor (String) -> Void)?
    @State private var store: SuiteModelShowcaseStore

    init(onBought: (@MainActor (String) -> Void)? = nil) {
        #if CAPTURE_STOREKIT
        // Capture rig only (never set in a shipping build): serves product prices from a local StoreKit test file.
        SuiteCaptureStoreKit.start(path: ProcessInfo.processInfo.environment["SUITE_STOREKIT"] ?? "")
        #endif
        self.onBought = onBought
        _store = State(initialValue: Self.makeStore())
    }

    static func makeStore() -> SuiteModelShowcaseStore {
        let model = SuitePaywallModel(bundleID: MiSpeaksSuiteConfig.bundleID, family: .utility,
                                      lifetimeProductID: MiSpeaksSuiteConfig.lifetimeProductID,
                                      ownSubscriptionIDs: MiSpeaksSuiteConfig.ownSubscriptionIDs)
        model.onPurchased = { await MiSpeaksSuite.shared.purchased() }
        return SuiteModelShowcaseStore(model: model) { _, tier in
            isOwned(tier: tier, hasPremium: EntitlementManager.userDefaults.bool(forKey: "hasPremium"),
                    suiteCovers: MiSpeaksSuite.cachedCovers)
        }
    }

    /// Nobody is sold what they have: Premium's own plans once Premium is on, the Suite's once it covers this app.
    /// Ultimate stays on offer to a Suite member.
    nonisolated static func isOwned(tier: SuiteTier?, hasPremium: Bool, suiteCovers: Bool) -> Bool {
        guard let tier else { return hasPremium }
        return tier == .suite && suiteCovers
    }

    var body: some View {
        SuiteShowcaseView(store: store, content: .miSpeaks(), style: .miSpeaks, onBought: onBought)
    }
}

/// The paywall as a sheet of its own.
@MainActor
struct MiSpeaksPaywallSheet: View {
    var body: some View { MiSpeaksShowcase() }
}

/// The "Miller Suite" row in PremiumView: opens the paywall, or shows the status and a manage link
/// when the Suite is what provides Premium.
@MainActor
struct MiSpeaksSuiteRow: View {
    @ObservedObject private var suite = MiSpeaksSuite.shared
    @State private var showingPaywall = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if suite.covers {
                Label(String(localized: "Premium is included with Miller Suite"), systemImage: "checkmark.seal.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityIdentifier("premium.suite.status")
                Link(destination: MiSpeaksSuiteConfig.manageSubscriptionsURL) {
                    Label(String(localized: "Manage subscription"), systemImage: "creditcard")
                        .font(.subheadline)
                }
                .accessibilityIdentifier("premium.suite.manage")
            } else {
                Button {
                    showingPaywall = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "square.stack.3d.up.fill")
                            .font(.title3)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(localized: "Miller Suite"))
                                .font(.subheadline.weight(.semibold))
                            Text(String(localized: "One subscription for Premium here and in every Miller app."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("premium.suite.row")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $showingPaywall) { MiSpeaksPaywallSheet() }
    }
}
