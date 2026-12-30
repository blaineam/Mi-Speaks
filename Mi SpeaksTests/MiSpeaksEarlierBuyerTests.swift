//
//  MiSpeaksEarlierBuyerTests.swift
//  Mi SpeaksTests
//
//  People who paid for Mi Speaks keep everything, and the one-time Ultimate Lifetime is accepted.
//  Mi Speaks was always a free download, so the earlier buyers are Premium buyers (own purchases),
//  never a version or date cutoff.
//

import XCTest
import MillerSuite
@testable import Mi_Speaks

final class MiSpeaksEarlierBuyerTests: XCTestCase {
    private func downloaded(_ version: String, _ env: SuiteGrandfather.Environment = .production) -> Bool {
        SuiteGrandfather.isGrandfathered(originalAppVersion: version, originalPurchaseDate: Date(timeIntervalSince1970: 1_700_000_000),
                                         environment: env, cutoff: MiSpeaksEarlierBuyer.downloadCutoff)
    }

    func testAFreeDownloadIsNeverAnEarlierBuyer() {
        for v in ["1", "60", "89", "90", "2.0.0", "2.1.1", "2.1.2"] { XCTAssertFalse(downloaded(v), v) }
        XCTAssertFalse(downloaded("89", .sandbox))
    }

    func testEveryOwnPremiumPurchaseKeepsEverything() {
        XCTAssertEqual(Set(MiSpeaksEarlierBuyer.ownProductIDs),
                       ["Mi_Speaks.Premium_Monthly", "Mi_Speaks.Premium_Yearly", "Mi_Speaks.Premium_Lifetime"])
        XCTAssertEqual(MiSpeaksSuiteConfig.lifetimeProductID, "Mi_Speaks.Premium_Lifetime")
    }

    func testTheFirstSuiteReleaseIsAboveEveryUploadedBuild() {
        XCTAssertEqual(MiSpeaksSuiteConfig.firstSuiteVersion, "2.1.2")
        XCTAssertGreaterThan(MiSpeaksSuiteConfig.firstSuiteBuild, 89)
        let info = Bundle.main.infoDictionary
        // 2.1.2 (90) was the first Suite release and is on sale; every build since is that one or later.
        XCTAssertEqual(MiSpeaksSuiteConfig.firstSuiteBuild, 90)
        let version = info?["CFBundleShortVersionString"] as? String ?? ""
        XCTAssertNotEqual(version.compare(MiSpeaksSuiteConfig.firstSuiteVersion, options: .numeric), .orderedAscending, version)
        XCTAssertGreaterThanOrEqual(Int(info?["CFBundleVersion"] as? String ?? "") ?? 0, MiSpeaksSuiteConfig.firstSuiteBuild)
    }

    // MARK: Ultimate Lifetime

    func testTheUltimateLifetimeIsTheProductCreatedInAppStoreConnect() {
        XCTAssertEqual(MiSpeaksSuiteConfig.ultimateLifetimeProductID, "com.blaineam.Mi_Speaks.suite.ultimate.lifetime")
        let parsed = SuiteProductID.parse(MiSpeaksSuiteConfig.ultimateLifetimeProductID)
        XCTAssertEqual(parsed?.tier, .ultimate)
        XCTAssertEqual(parsed?.period, .lifetime)
        XCTAssertTrue(parsed?.isLifetime ?? false)
        XCTAssertTrue(parsed?.belongs(to: MiSpeaksSuiteConfig.bundleID) ?? false)
    }

    func testOnlyTheUltimateLifetimeIsOneTime() {
        for id in ["com.blaineam.Mi_Speaks.suite.suite.monthly", "com.blaineam.Mi_Speaks.suite.suite.yearly",
                   "com.blaineam.Mi_Speaks.suite.ultimate.monthly", "com.blaineam.Mi_Speaks.suite.ultimate.yearly"] {
            XCTAssertFalse(SuiteProductID.parse(id)?.isLifetime ?? true, id)
        }
        XCTAssertNil(SuiteProductID.parse("com.blaineam.Mi_Speaks.suite.suite.lifetime"))
    }

    func testSuiteProductsAreAnsweredToThisApp() {
        let ids = ["suite.monthly", "suite.yearly", "ultimate.monthly", "ultimate.yearly", "ultimate.lifetime"]
            .map { "com.blaineam.Mi_Speaks.suite.\($0)" }
        for id in ids { XCTAssertTrue(SuiteProductID.parse(id)?.belongs(to: MiSpeaksSuiteConfig.bundleID) ?? false, id) }
    }
}

/// What the plans screen offers and what it holds back.
final class MiSpeaksShowcaseTests: XCTestCase {

    @MainActor
    func testTheScreenFeaturesEveryPremiumProduct() {
        XCTAssertEqual(Set(SuiteShowcaseContent.miSpeaks().featured), Set(MiSpeaksEarlierBuyer.ownProductIDs))
    }

    func testNobodyIsSoldWhatTheyHave() {
        // Nothing bought: everything is on offer.
        for tier: SuiteTier? in [nil, .suite, .ultimate] {
            XCTAssertFalse(MiSpeaksShowcase.isOwned(tier: tier, hasPremium: false, suiteCovers: false))
        }
        // Premium of their own: the bundles stay on offer.
        XCTAssertTrue(MiSpeaksShowcase.isOwned(tier: nil, hasPremium: true, suiteCovers: false))
        XCTAssertFalse(MiSpeaksShowcase.isOwned(tier: .suite, hasPremium: true, suiteCovers: false))
        // A Suite member: only Ultimate is left.
        XCTAssertTrue(MiSpeaksShowcase.isOwned(tier: .suite, hasPremium: true, suiteCovers: true))
        XCTAssertFalse(MiSpeaksShowcase.isOwned(tier: .ultimate, hasPremium: true, suiteCovers: true))
    }
}
