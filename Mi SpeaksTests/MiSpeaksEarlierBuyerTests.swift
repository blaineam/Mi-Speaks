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
        XCTAssertEqual(info?["CFBundleShortVersionString"] as? String, MiSpeaksSuiteConfig.firstSuiteVersion)
        XCTAssertEqual(Int(info?["CFBundleVersion"] as? String ?? ""), MiSpeaksSuiteConfig.firstSuiteBuild)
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

    func testThePaywallListsTheLifetimeAsItsOwnOneTimePlan() {
        let shape = SuitePaywallModel.suiteShape(of: MiSpeaksSuiteConfig.ultimateLifetimeProductID)
        XCTAssertEqual(shape?.tier, .ultimate)
        XCTAssertEqual(shape?.kind, .lifetime)
        for id in ["com.blaineam.Mi_Speaks.suite.suite.monthly", "com.blaineam.Mi_Speaks.suite.ultimate.yearly"] {
            XCTAssertNotEqual(SuitePaywallModel.suiteShape(of: id)?.kind, .lifetime, id)
        }
    }

    func testSuiteProductsAreAnsweredToThisApp() {
        let ids = ["suite.monthly", "suite.yearly", "ultimate.monthly", "ultimate.yearly", "ultimate.lifetime"]
            .map { "com.blaineam.Mi_Speaks.suite.\($0)" }
        for id in ids { XCTAssertTrue(SuiteProductID.parse(id)?.belongs(to: MiSpeaksSuiteConfig.bundleID) ?? false, id) }
    }
}
