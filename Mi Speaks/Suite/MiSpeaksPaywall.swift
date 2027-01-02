//
//  MiSpeaksPaywall.swift
//  Mi Speaks
//
//  The plans screen: Premium (monthly, yearly, lifetime), Miller Suite and Ultimate on the shared showcase paywall
//  (what it shows is in MiSpeaksPaywallContent.swift), and the card above it for someone who already has Premium.
//  Prices never appear here; StoreKit supplies them.
//

import SwiftUI
import StoreKit
import MillerSuite

/// The showcase paywall with Mi Speaks' purchases. A purchase or restore re-reads the Suite answer and Premium.
@MainActor
struct MiSpeaksShowcase: View {
    /// Nil closes the screen after a purchase.
    private let onBought: (@MainActor (String) -> Void)?
    @State private var store: any SuiteShowcaseStore
    /// Someone with Premium: the thank-you card goes under the headline.
    private let member: Bool
    /// Premium can arrive while the screen is up (a restore, the Suite's answer).
    @AppStorage("hasPremium", store: EntitlementManager.userDefaults) private var premium = false

    init(member: Bool = false, onBought: (@MainActor (String) -> Void)? = nil) {
        self.member = member
        #if CAPTURE_STOREKIT
        // Capture rig only (never set in a shipping build): serves product prices from a local StoreKit test file.
        SuiteCaptureStoreKit.start(path: ProcessInfo.processInfo.environment["SUITE_STOREKIT"] ?? "")
        #endif
        self.onBought = onBought
        #if DEBUG
        if UITestMode.pricesUnreachable {
            _store = State(initialValue: UnreachableShowcaseStore())
            return
        }
        #endif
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
        SuiteShowcaseView(store: store, content: .miSpeaks(member: member), style: .miSpeaks, onBought: onBought,
                          banner: member ? AnyViewBox(MiSpeaksMemberCard()) : nil,
                          closeIdentifier: member ? "premium.done" : "SuiteShowcaseClose",
                          member: member || premium)
    }
}

#if DEBUG
/// UI tests only: what the screen gets when the App Store cannot be reached. A real one cannot be counted on to fail.
@MainActor @Observable
final class UnreachableShowcaseStore: SuiteShowcaseStore {
    let offers: [SuiteShowcaseOffer] = []
    let busy = false
    let message: String? = "Could not reach the App Store. Try again later."
    func load() async {}
    func buy(_ id: String) async -> SuiteShowcaseOutcome { .failed }
    func restore() async {}
}
#endif

/// The paywall as a sheet of its own.
@MainActor
struct MiSpeaksPaywallSheet: View {
    var body: some View { MiSpeaksShowcase() }
}

/// What someone who has Premium sees on the showcase, under its headline: thanks, where their Premium comes from, and the way to manage it.
/// The showcase under it marks what is theirs and sells none of it again.
@MainActor
struct MiSpeaksMemberCard: View {
    @ObservedObject private var suite = MiSpeaksSuite.shared
    @EnvironmentObject private var purchases: PurchaseManager
    @Environment(\.colorScheme) private var scheme

    private var theme: SuiteTheme { scheme == .dark ? SuiteShowcaseStyle.miSpeaks.dark : SuiteShowcaseStyle.miSpeaks.light }

    /// The showcase's colors are written as "#RRGGBB"; the package keeps its own reader to itself.
    private static func color(_ hex: String) -> Color {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
        return Color(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }

    /// The plans bought in Mi Speaks, named as the App Store names them.
    private var ownPlans: [Product] { purchases.products.filter { purchases.purchasedProductIDs.contains($0.id) } }

    var body: some View {
        let ink = Self.color(theme.textPrimary), soft = Self.color(theme.textSecondary)
        let accent = LinearGradient(colors: theme.accent.map(Self.color), startPoint: .topLeading, endPoint: .bottomTrailing)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("You have Premium")
                        .font(.system(.headline, design: .rounded, weight: .bold))
                        .foregroundStyle(ink)
                        .accessibilityIdentifier("premium.owned")
                    Text("Thank you — every feature of Mi Speaks is unlocked.")
                        .font(.footnote)
                        .foregroundStyle(soft)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            if suite.covers {
                Text("Premium is included with Miller Suite")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(ink)
                    .accessibilityIdentifier("premium.suite.status")
            }
            ForEach(ownPlans) { plan in
                Text(plan.displayName)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(ink)
                    .accessibilityIdentifier("premium.plan")
            }
            if suite.covers || ownPlans.contains(where: { $0.type == .autoRenewable }) {
                Link(destination: MiSpeaksSuiteConfig.manageSubscriptionsURL) {
                    Label("Manage subscription", systemImage: "creditcard")
                        .font(.footnote.weight(.semibold))
                }
                .accessibilityIdentifier("premium.suite.manage")
            }
        }
        .multilineTextAlignment(.leading)
        .padding(14)
        .frame(maxWidth: 640, alignment: .leading)
        .background(Self.color(theme.surface), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Self.color(theme.surfaceStroke)) }
        .frame(maxWidth: .infinity)
        .tint(Self.color(theme.accent.first ?? "#C81590"))
        .task { try? await purchases.loadProducts() }
    }
}
