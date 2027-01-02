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

/// The phone-shaped hero with the empty sky above its drawing trimmed, for a frame too short to show all of it.
private struct RaisedHero: View {
    private static let size = CGSize(width: 1118, height: 1352)
    /// Rows of the picture above the app icon.
    private static let sky: CGFloat = 235

    var body: some View {
        GeometryReader { g in
            let scale = max(g.size.width / Self.size.width, g.size.height / Self.size.height)
            let width = Self.size.width * scale, height = Self.size.height * scale
            Image("Paywall-hero").resizable()
                .frame(width: width, height: height)
                .offset(x: (g.size.width - width) / 2, y: -min(Self.sky * scale, height - g.size.height))
                .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
                .clipped()
        }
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
