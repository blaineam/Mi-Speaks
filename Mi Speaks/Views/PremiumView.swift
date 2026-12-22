//
//  PremiumView.swift
//  Mi Speaks
//
//  Created by Blaine Miller on 7/17/23.
//
//  Rebuilt on StoreKit's own `SubscriptionStoreView`. The hand-rolled product
//  list it replaced showed a bare `displayName` + `displayPrice` per product,
//  which meant:
//    - the 7-day free trial (Yearly only) was invisible (an introductory offer has to be
//      read off `product.subscription` and rendered by hand),
//    - no plan was recommended and no per-month equivalent was shown, so the
//      yearly plan looked like the expensive one,
//    - none of the renewal terms Apple requires near a subscribe button were
//      present, which is a review risk on every submission.
//  `SubscriptionStoreView` renders the offer badge, the eligibility check,
//  the disclosures and the localized price strings for free.
//
//  Lifetime is a non-consumable, so it cannot live inside the subscription
//  store view — it gets its own `ProductView` underneath.
//

import SwiftUI
import StoreKit

struct PremiumView: View {

    /// The ASC subscription group holding Premium-Monthly + Premium-Yearly.
    private static let premiumGroupID = "21363737"
    private static let lifetimeProductID = "Mi_Speaks.Premium_Lifetime"

    @EnvironmentObject
    private var entitlementManager: EntitlementManager

    @EnvironmentObject
    private var purchaseManager: PurchaseManager

    @Environment(\.dismiss) private var dismiss

    private let benefits: [(icon: String, title: LocalizedStringKey, detail: LocalizedStringKey)] = [
        ("books.vertical.fill", "Unlimited library",
         "Keep every book, article and document, each with its own place marked."),
        ("icloud.fill", "On all your devices",
         "Your library and reading position follow you to iPad and Apple Watch."),
        ("waveform", "Export to audio",
         "Turn anything into an audio file you can keep — rendered on device, always offline."),
        ("bolt.fill", "Every playback speed",
         "From 0.5× for dense material up to Turbo when you're skimming."),
    ]

    var body: some View {
        if entitlementManager.hasPremium {
            thankYou
        } else {
            storefront
                .onAppear { PlansOffer.center.plansOpened() }
        }
    }

    // MARK: - Purchased

    private var thankYou: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 56))
                .foregroundStyle(Color.accentColor)
            Text("You have Premium")
                .font(.title.weight(.bold))
                .accessibilityIdentifier("premium.owned")
            Text("Thank you — every feature of Mi Speaks is unlocked.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            MiSpeaksSuiteRow()
                .padding(.top, 8)
            Button("Done") { dismiss() }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("premium.done")
                .padding(.top, 8)
        }
        .padding(32)
    }

    // MARK: - Storefront

    private var storefront: some View {
        SubscriptionStoreView(groupID: Self.premiumGroupID) {
            marketingHeader
        }
        .subscriptionStoreControlStyle(.prominentPicker)
        .subscriptionStoreButtonLabel(.multiline)
        .storeButton(.visible, for: .restorePurchases)
        .storeButton(.visible, for: .redeemCode)
        .subscriptionStorePolicyDestination(
            url: URL(string: "https://wemiller.com/terms")!, for: .termsOfService
        )
        .subscriptionStorePolicyDestination(
            url: URL(string: "https://wemiller.com/privacy")!, for: .privacyPolicy
        )
        .onInAppPurchaseCompletion { _, result in
            // StoreKit's own views finish the transaction; this only refreshes
            // the cached entitlement so the sheet flips to `thankYou`.
            if case .success(.success) = result {
                await purchaseManager.updatePurchasedProducts()
            }
        }
    }

    @ViewBuilder
    private var marketingHeader: some View {
        VStack(spacing: 14) {
            Image(uiImage: #imageLiteral(resourceName: "Logo.png"))
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 72)

            Text("Mi Speaks Premium")
                .font(.title.weight(.bold))
                .accessibilityIdentifier("premium.title")
                .multilineTextAlignment(.center)

            Text("Reading whole documents is free. Premium is for keeping them.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            VStack(alignment: .leading, spacing: 14) {
                ForEach(benefits, id: \.icon) { benefit in
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: benefit.icon)
                            .font(.title3)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(benefit.title)
                                .font(.subheadline.weight(.semibold))
                            Text(benefit.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(.top, 4)

            lifetimeOption

            MiSpeaksSuiteRow()
                .padding(.top, 8)
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 8)
    }

    /// The buy-once escape hatch, deliberately kept: "I don't want another
    /// subscription" is a real reason people leave, and every large competitor
    /// in this category is subscription-only.
    @ViewBuilder
    private var lifetimeOption: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Rather not subscribe?")
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("premium.lifetime")
            ProductView(id: Self.lifetimeProductID)
                .productViewStyle(.compact)
                .onInAppPurchaseCompletion { _, result in
                    if case .success(.success) = result {
                        await purchaseManager.updatePurchasedProducts()
                    }
                }
        }
        .padding(.top, 12)
    }
}
