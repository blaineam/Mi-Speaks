//
//  MiSpeaksPaywall.swift
//  Mi Speaks
//
//  Mi Speaks' face of the Miller Suite: the themed paywall sheet and the row
//  shown in PremiumView. Prices never appear here; StoreKit supplies them.
//  The features listed are the existing Premium benefits; nothing new is gated.
//

import SwiftUI
import MillerSuite

enum MiSpeaksPaywall {
    /// Derived from Mi Speaks' look: the pink-magenta AccentColor (#FF49F0, hue about 306 degrees) over deep
    /// plum surfaces. Every colour sits outside hue 32-68 (no yellow, gold or amber).
    static let theme = SuiteTheme(
        background: ["#12071A", "#2A1140"],
        surface: "#301544",
        surfaceStroke: "#522A6E",
        accent: ["#FF49F0", "#A855FF"],
        textPrimary: "#FBF1FF",
        textSecondary: "#CDB4DC",
        onAccent: "#1A0720",
        cornerRadius: 20,
        surfaceStyle: .glass,
        motion: .full,
        haptics: true,
        titleDesign: .rounded,
        bodyDesign: .standard)

    @MainActor
    static var content: SuitePaywallContent {
        SuitePaywallContent(
            appName: "Mi Speaks",
            headline: String(localized: "Mi Speaks, with Premium switched on"),
            covers: String(localized: "Included in Ultimate and Miller Suite"),
            features: [
                .init(title: String(localized: "Unlimited library"),
                      detail: String(localized: "Keep every book, article and document, each with its own place marked."),
                      symbol: "books.vertical.fill"),
                .init(title: String(localized: "On all your devices"),
                      detail: String(localized: "Your library and reading position follow you to iPad and Apple Watch."),
                      symbol: "icloud.fill"),
                .init(title: String(localized: "Export to audio"),
                      detail: String(localized: "Turn anything into an audio file you can keep — rendered on device, always offline."),
                      symbol: "waveform"),
                .init(title: String(localized: "Every playback speed"),
                      detail: String(localized: "From 0.5× for dense material up to Turbo when you're skimming."),
                      symbol: "bolt.fill"),
            ],
            hero: AnyViewBox(MiSpeaksPaywallHero()),
            termsURL: MiSpeaksSuiteConfig.termsURL,
            privacyURL: MiSpeaksSuiteConfig.privacyURL)
    }
}

/// A simple hero: the app mark on a soft magenta glow with sound rings around it.
struct MiSpeaksPaywallHero: View {
    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            ZStack {
                RadialGradient(colors: [Color(red: 1, green: 0.286, blue: 0.941).opacity(0.5),
                                        Color(red: 0.16, green: 0.07, blue: 0.25).opacity(0)],
                               center: .center, startRadius: 4, endRadius: size * 0.75)
                ForEach(0..<3, id: \.self) { ring in
                    Circle()
                        .strokeBorder(.white.opacity(0.16 - Double(ring) * 0.04), lineWidth: 1)
                        .frame(width: size * (0.58 + CGFloat(ring) * 0.16), height: size * (0.58 + CGFloat(ring) * 0.16))
                }
                Group {
                    if let logo = UIImage(named: "Logo.png") {
                        Image(uiImage: logo).resizable().scaledToFit()
                    } else {
                        Image(systemName: "waveform").resizable().scaledToFit().padding(size * 0.08)
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: size * 0.4, height: size * 0.4)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.09, style: .continuous))
                .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityHidden(true)
    }
}

/// The themed paywall as a sheet. Purchases refresh the Suite answer and Premium, then close it.
@MainActor
struct MiSpeaksPaywallSheet: View {
    @State private var model = SuitePaywallModel(bundleID: MiSpeaksSuiteConfig.bundleID, family: .utility,
                                                 lifetimeProductID: MiSpeaksSuiteConfig.lifetimeProductID)
    @EnvironmentObject private var entitlementManager: EntitlementManager
    @Environment(\.dismiss) private var dismiss

    init() {
        #if CAPTURE_STOREKIT
        // Capture rig only (never set in a shipping build): serves product prices from a local StoreKit test file.
        SuiteCaptureStoreKit.start(path: ProcessInfo.processInfo.environment["SUITE_STOREKIT"] ?? "")
        #endif
    }

    var body: some View {
        SuitePaywallView(model: model, content: MiSpeaksPaywall.content, theme: MiSpeaksPaywall.theme)
            .task {
                model.onPurchased = {
                    await MiSpeaksSuite.shared.purchased()
                    if entitlementManager.hasPremium { dismiss() }
                }
            }
    }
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
