//
//  MiSpeaksSuite.swift
//  Mi Speaks
//
//  The Miller Suite layer. Mi Speaks is already freemium (a free download plus
//  Premium), so nothing new is gated. This only adds more ways to hold Premium:
//
//      hasPremium = own purchase (PurchaseManager)  OR  Suite/Ultimate covers this app
//
//  "Own purchase" is Premium Monthly, Yearly or Lifetime. The Suite side is a
//  Suite or Ultimate subscription, or the one-time Ultimate Lifetime. An own
//  purchase is never revoked by the Suite, and the Suite is never revoked by an
//  own purchase. Mi Speaks' own Premium Lifetime stays as the per-app one-time.
//
//  Earlier buyers: Mi Speaks has always been a free download, so there is no
//  paid-download era to grandfather by version or date (a cutoff would hand
//  Premium to everyone who ever installed it). Everyone who paid did so through
//  Premium, and those purchases keep working forever (see `MiSpeaksEarlierBuyer`).
//

import Foundation
import StoreKit
import Security
import CryptoKit
import MillerSuite

enum MiSpeaksSuiteConfig {
    /// The app's real bundle id (matches the private registry entry).
    static let bundleID = "com.blaineam.Mi-Speaks"
    /// The existing Premium Lifetime non-consumable, offered on the paywall as the per-app lifetime.
    static let lifetimeProductID = "Mi_Speaks.Premium_Lifetime"
    /// The app's own subscriptions, in the same subscription group as the Suite plans.
    static let ownSubscriptionIDs = ["Mi_Speaks.Premium_Monthly", "Mi_Speaks.Premium_Yearly"]
    /// The one-time Ultimate Lifetime sold in this app (a Suite product: it unlocks every Miller app).
    static let ultimateLifetimeProductID = SuiteProductID(bundleID: bundleID, tier: .ultimate, period: .lifetime).string
    /// The first release that carries the Suite. Version and build of the project must match these.
    static let firstSuiteVersion = "2.1.2"
    static let firstSuiteBuild = 90
    /// Shared keychain group (the team prefix is read at runtime).
    static let keychainGroup = "com.blainemiller.suite.entitlement"
    static let keychainService = "suite"
    static let cloudContainer = "iCloud.com.blainemiller.suite"
    static let manageSubscriptionsURL = URL(string: "https://apps.apple.com/account/subscriptions")!
    static let privacyURL = URL(string: "https://wemiller.com/privacy")!
    static let termsURL = URL(string: "https://wemiller.com/terms")!
}

/// Who keeps Premium without a Suite. Mi Speaks was never a paid download, so no version or date counts: the earlier
/// buyers are the people who bought Premium, and `PurchaseManager` keeps honouring those purchases whatever the version.
enum MiSpeaksEarlierBuyer {
    /// Every product that grants Premium on its own.
    static var ownProductIDs: [String] { [MiSpeaksSuiteConfig.lifetimeProductID] + MiSpeaksSuiteConfig.ownSubscriptionIDs }

    /// Deliberately empty: a cutoff would unlock Premium for everyone who installed the free app.
    static let downloadCutoff = SuiteGrandfather.Cutoff()
}

/// Refuses every chain. Used when the bundled Apple root is missing, so nothing is trusted by accident.
private struct MiSpeaksDenyAllTrust: SuiteTrust {
    func leafKey(chain: [Data], at date: Date) throws -> P256.Signing.PublicKey { throw SuiteError.untrustedChain }
}

@MainActor
final class MiSpeaksSuite: ObservableObject {
    static let shared = MiSpeaksSuite()

    /// True when a Miller Suite / Ultimate subscription covers Mi Speaks right now.
    /// This is only the Suite half of Premium; the app ORs it with its own purchase.
    @Published private(set) var covers: Bool

    nonisolated private static let lastKnownKey = "MiSpeaksSuite.lastKnownCovers"

    /// The last answer, readable without creating the model (and without touching CloudKit or the keychain).
    /// PurchaseManager and EntitlementManager OR this in; the model keeps it fresh.
    nonisolated static var cachedCovers: Bool {
        #if DEBUG
        if debugForcesPro { return true }
        #endif
        return UserDefaults.standard.bool(forKey: lastKnownKey)
    }

    /// Set once at launch: re-derives hasPremium from the own purchases plus this Suite answer.
    var reloadPremium: (@MainActor () async -> Void)?

    private let access: SuiteAccess
    private var refreshTask: Task<Void, Never>?
    private var updatesTask: Task<Void, Never>?

    /// Hosts of unit tests and the gated screenshot flow never start services (CKContainer traps when the
    /// container is not provisioned for the running build).
    private static var skipsServices: Bool {
        #if DEBUG
        if UITestMode.isActive { return true }
        #endif
        return NSClassFromString("XCTestCase") != nil || ScreenshotMode.isActive
    }

    private init() {
        covers = Self.cachedCovers

        let trust: SuiteTrust
        if let url = Bundle.main.url(forResource: "AppleRootCA-G3", withExtension: "cer"),
           let der = try? Data(contentsOf: url) {
            trust = AppleChainTrust(rootCertificateDER: der)
        } else {
            trust = MiSpeaksDenyAllTrust()
        }

        let catalog: SuiteCatalog
        if let url = Bundle.main.url(forResource: "MillerSuiteRegistry", withExtension: "json"),
           let data = try? Data(contentsOf: url), let loaded = try? SuiteCatalog(registryJSON: data) {
            catalog = loaded
        } else {
            catalog = SuiteCatalog()   // private registry absent: the Suite covers nothing, own Premium still works
        }

        // One rule for every app (MillerSuite): sandbox purchases count only in a build installed with a sandbox receipt
        // (TestFlight, App Review), so a Suite bought in another app's TestFlight build unlocks this one too.
        let environments = SuiteEnvironment.forThisBuild
        let verifier = SuiteVerifier(trust: trust,
                                     allowedBundleIDs: catalog.sellingBundleIDs.union([MiSpeaksSuiteConfig.bundleID]),
                                     acceptedEnvironments: environments)

        let keychain = KeychainEntitlementStore(accessGroup: Self.keychainAccessGroup(), service: MiSpeaksSuiteConfig.keychainService)
        let stores: [SuiteEntitlementStore] = Self.skipsServices
            ? [keychain]
            : [keychain, CloudKitEntitlementStore(containerID: MiSpeaksSuiteConfig.cloudContainer)]

        access = SuiteAccess(verifier: verifier, stores: stores,
                             own: StoreKitSuiteSource(bundleID: MiSpeaksSuiteConfig.bundleID), catalog: catalog)
    }

    // MARK: Refresh

    /// Call at launch. Starts the StoreKit update listener (once) and a first refresh.
    func start() {
        guard !Self.skipsServices else { return }
        if updatesTask == nil {
            // PurchaseManager finishes transactions; this only re-reads the Suite answer.
            updatesTask = Task { [weak self] in
                for await _ in Transaction.updates { await self?.refresh() }
            }
        }
        Task { await refresh() }
    }

    /// Re-reads every source (launch, scene-active, Transaction.updates, after a purchase).
    /// Concurrent callers share one pass.
    func refresh() async {
        if let refreshTask { await refreshTask.value; return }
        let task = Task { await self.performRefresh() }
        refreshTask = task
        await task.value
        refreshTask = nil
    }

    /// After the paywall completes a purchase (Suite subscription or the Premium Lifetime): re-read the Suite
    /// and always re-derive Premium, since a lifetime purchase never changes the Suite answer.
    func purchased() async {
        await refresh()
        await reloadPremium?()
    }

    private func performRefresh() async {
        #if DEBUG
        if Self.debugForcesPro { set(true); return }
        #endif
        guard !Self.skipsServices else { return }
        _ = await access.refresh()
        var now = await access.covers(bundleID: MiSpeaksSuiteConfig.bundleID)
        if !now && covers, (try? await AppTransaction.shared) == nil {
            // Could not read the purchase record (offline, App Store unreachable): keep what we knew.
            now = true
        }
        set(now)
    }

    private func set(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: Self.lastKnownKey)
        guard covers != value else { return }
        covers = value
        Task { await reloadPremium?() }
    }

    #if DEBUG
    /// `MISPEAKS_SUITE_FORCE_PRO=1` in the environment or `-MISPEAKS_SUITE_FORCE_PRO` as an argument.
    /// Compiled out of release builds.
    nonisolated static var debugForcesPro: Bool {
        let info = ProcessInfo.processInfo
        return info.environment["MISPEAKS_SUITE_FORCE_PRO"] == "1" || info.arguments.contains("-MISPEAKS_SUITE_FORCE_PRO")
    }
    #endif

    // MARK: Keychain group

    /// The shared keychain group needs the team prefix. It is read from the app's default group by writing one
    /// probe item (the app's own group is listed first in its entitlements, so it is the default).
    private static func keychainAccessGroup() -> String? {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "MiSpeaksSuitePrefixProbe",
            kSecAttrAccount as String: "probe",
        ]
        var query = base
        query[kSecReturnAttributes as String] = true
        var out: CFTypeRef?
        var status = SecItemCopyMatching(query as CFDictionary, &out)
        if status == errSecItemNotFound {
            var add = base
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            add[kSecReturnAttributes as String] = true
            status = SecItemAdd(add as CFDictionary, &out)
        }
        guard status == errSecSuccess, let attrs = out as? [String: Any],
              let group = attrs[kSecAttrAccessGroup as String] as? String,
              let team = group.split(separator: ".").first, !team.isEmpty else { return nil }
        return "\(team).\(MiSpeaksSuiteConfig.keychainGroup)"
    }
}
