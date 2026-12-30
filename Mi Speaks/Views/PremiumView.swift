//
//  PremiumView.swift
//  Mi Speaks
//
//  Created by Blaine Miller on 7/17/23.
//
//  Someone without Premium gets the showcase paywall (Suite/MiSpeaksPaywall.swift), which shows the price, trial and
//  renewal terms from the App Store. Someone with Premium gets a short thank-you with the Miller Suite row.
//

import SwiftUI

struct PremiumView: View {

    @EnvironmentObject
    private var entitlementManager: EntitlementManager

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if entitlementManager.hasPremium {
            thankYou
        } else {
            // Stays open after a purchase, so the thank-you takes its place.
            MiSpeaksShowcase(onBought: { _ in })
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
}
