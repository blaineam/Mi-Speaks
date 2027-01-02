//
//  MiSpeaksPaywallContent.swift
//  Mi Speaks
//
//  What Mi Speaks's paywall shows. Buying stays in the app's own store.
//

import SwiftUI
import MillerSuite

extension SuiteShowcaseStyle {
    static let miSpeaks = SuiteShowcaseStyle(
        light: SuiteTheme(background: ["#FFFFFF", "#FFF0F8"], surface: "#FFEFF7", surfaceStroke: "#EFD0DF", accent: ["#C81590", "#C4163F"],
                                  textPrimary: "#2A0E1E", textSecondary: "#765465", titleDesign: .rounded),
        dark: SuiteTheme(background: ["#16040F", "#2E0A20"], surface: "#38102A", surfaceStroke: "#602045", accent: ["#C81590", "#C4163F"],
                                  textPrimary: "#FFFFFF", textSecondary: "#EBC3D8", titleDesign: .rounded))
}

/// The headline's picture when the member card takes some of its room: the drawing stays whole.
private struct RaisedHero: View {
    var body: some View {
        GeometryReader { g in
            if g.size.width >= 520 { wide(g.size) } else { narrow(g.size) }
        }
    }

    /// Phones: the tall picture, without the sky above the app icon.
    private func narrow(_ frame: CGSize) -> some View {
        let scale = max(frame.width / 1118, frame.height / 1352)
        return Image("Paywall-hero").resizable()
            .frame(width: 1118 * scale, height: 1352 * scale)
            .offset(x: (frame.width - 1118 * scale) / 2, y: -min(235 * scale, 1352 * scale - frame.height))
            .frame(width: frame.width, height: frame.height, alignment: .topLeading)
            .clipped()
    }

    /// iPad and Mac: filling the width would put the headline across the drawing, so the wide picture is sized to sit
    /// above it, its sides faded into the same colors.
    private func wide(_ frame: CGSize) -> some View {
        // Rows 85 to 648 of the 1800 by 1120 picture hold the drawing.
        let scale = min((frame.height - 72) / 563, max(frame.width / 1800, 0.3))
        return ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.99, green: 0.43, blue: 0.87), Color(red: 0.89, green: 0.13, blue: 0.51),
                                    Color(red: 0.71, green: 0, blue: 0.19)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image("Paywall-hero-wide").resizable()
                .frame(width: 1800 * scale, height: 1120 * scale)
                .mask {
                    LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.18),
                                           .init(color: .black, location: 0.82), .init(color: .clear, location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                }
                .offset(y: 8 - 85 * scale)
        }
        .frame(width: frame.width, height: frame.height, alignment: .top)
        .clipped()
    }
}

extension SuiteShowcaseContent {
    /// - Parameters:
    ///   - thanks: takes the place of the "free for everyone" line, for example for someone who bought the app before it went free.
    ///   - freePick: only for an app that gives one pack away, and only until it is used.
    @MainActor static func miSpeaks(member: Bool = false, thanks: String? = nil, freePick: FreePick? = nil) -> SuiteShowcaseContent {
        func picture(_ name: String, from: CGFloat = 520) -> AnyViewBox { AnyViewBox(PaywallPicture(narrow: "Paywall-\(name)", wide: "Paywall-\(name)-wide", from: from)) }
        return SuiteShowcaseContent(
            appName: "Mi Speaks",
            headline: String(localized: "Your whole library,\nread aloud"),
            subheadline: String(localized: "Keep every book and article, on every device, and take them with you as audio."),
            // The picture is shorter when the member card is there, so it is raised to keep its drawing whole.
            hero: member ? AnyViewBox(RaisedHero()) : picture("hero"),
            sections: [
                .card(.init(title: String(localized: "Room for everything"),
                            detail: String(localized: "Free keeps three. Premium keeps every one, with your place marked."),
                            artHeight: 190, art: picture("room-for-everything"))),
                .pair(.init(title: String(localized: "On all your devices"), detail: String(localized: "Pick up on iPad or Apple Watch where you stopped."), artHeight: 168, art: picture("on-all-your-devices", from: 300)),
                      .init(title: String(localized: "Every speed"), detail: String(localized: "From 0.5× up to Turbo."), artHeight: 168, art: picture("every-speed", from: 300))),
                .card(.init(title: String(localized: "Take it as audio"),
                            detail: String(localized: "Turn anything into a file you keep, made on your device."),
                            artHeight: 176, art: picture("take-it-as-audio"))),
            ],
            featured: ["Mi_Speaks.Premium_Monthly", "Mi_Speaks.Premium_Yearly", "Mi_Speaks.Premium_Lifetime"],
            preselected: "Mi_Speaks.Premium_Yearly",
            bundlesTitle: String(localized: "Or unlock every app I make"),
            bundles: [
                .init(tier: .suite, title: String(localized: "Miller Suite"), detail: String(localized: "Mi Speaks and every utility."),
                      art: AnyViewBox(PaywallBundles.wall(.suite, own: "com.blaineam.Mi-Speaks", colors: [Color(red: 0.247, green: 0.420, blue: 1.000), Color(red: 0.059, green: 0.639, blue: 0.780)]))),
                .init(tier: .ultimate, title: String(localized: "Ultimate"), detail: String(localized: "Every app and every game."),
                      art: AnyViewBox(PaywallBundles.wall(.ultimate, own: "com.blaineam.Mi-Speaks", colors: [Color(red: 0.247, green: 0.420, blue: 1.000), Color(red: 0.627, green: 0.169, blue: 0.878)]))),
            ],
            freeNote: thanks ?? String(localized: "Free for everyone: listen to whole documents, with no time limit."),
            freePick: freePick,
            termsURL: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!,
            privacyURL: URL(string: "https://wemiller.com/privacy/")!)
    }
}
