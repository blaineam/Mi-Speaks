//
//  PremiumView.swift
//  Mi Speaks
//
//  Created by Blaine Miller on 7/17/23.
//
//  Everyone gets the showcase paywall (Suite/MiSpeaksPaywall.swift), which shows the price, trial and renewal terms from
//  the App Store. Someone with Premium also gets a thank-you card above it saying where their Premium comes from.
//

import SwiftUI

struct PremiumView: View {

    @EnvironmentObject
    private var entitlementManager: EntitlementManager

    var body: some View {
        // One showcase for everyone, so it stays open through a purchase and the thank-you card arrives above it.
        VStack(spacing: 0) {
            if entitlementManager.hasPremium {
                MiSpeaksMemberCard()
            }
            MiSpeaksShowcase(onBought: { _ in })
        }
        .onAppear {
            if !entitlementManager.hasPremium { PlansOffer.center.plansOpened() }
        }
    }
}
