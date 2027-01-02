//
//  PurchaseManagerStoreKitTests.swift
//  Mi SpeaksTests
//
//  PurchaseManager and EntitlementManager against a real StoreKit test
//  session driven by the app's own "Mi Speaks.storekit" configuration — the
//  same three products App Store Connect sells (monthly and yearly
//  subscriptions with a free week, and Lifetime). Unlike PurchaseManagerTests
//  (initial-state checks), these buy, refund, expire and approve real
//  StoreKit transactions and assert what Premium does in response.
//
//  Hermetic: SKTestSession is local to the simulator, never touches the App
//  Store, and every test starts and ends with an empty transaction history.
//

import StoreKit
import StoreKitTest
import SwiftUI
import XCTest
@testable import Mi_Speaks

@MainActor
final class PurchaseManagerStoreKitTests: XCTestCase {

    nonisolated private static let monthly = "Mi_Speaks.Premium_Monthly"
    nonisolated private static let yearly = "Mi_Speaks.Premium_Yearly"
    nonisolated private static let lifetime = "Mi_Speaks.Premium_Lifetime"

    private var session: SKTestSession!
    private var entitlements: EntitlementManager!
    private var purchases: PurchaseManager!
    private var savedPremium: Any?

    override func setUp() async throws {
        try await super.setUp()
        savedPremium = EntitlementManager.userDefaults.object(forKey: "hasPremium")
        let session = try SKTestSession(configurationFileNamed: "Mi Speaks")
        try await offMain {
            session.resetToDefaultState()
            session.disableDialogs = true
            session.clearTransactions()
        }
        self.session = session
        await waitForStoreKit(toReport: [])

        entitlements = EntitlementManager()
        entitlements.hasPremium = false
        purchases = PurchaseManager(entitlementManager: entitlements)
    }

    override func tearDown() async throws {
        // Release the manager (cancelling its Transaction.updates listener)
        // before the session is reset, so nothing reacts to the reset or
        // holds the daemon while the next test's session starts.
        purchases = nil
        entitlements = nil
        if let session {
            try? await offMain {
                session.clearTransactions()
                session.resetToDefaultState()
            }
        }
        purchases = nil
        entitlements = nil
        session = nil
        if let savedPremium {
            EntitlementManager.userDefaults.set(savedPremium, forKey: "hasPremium")
        } else {
            EntitlementManager.userDefaults.removeObject(forKey: "hasPremium")
        }
        try await super.tearDown()
    }

    // MARK: Helpers

    private func product(_ id: String) async throws -> Product {
        try await purchases.loadProducts()
        return try XCTUnwrap(purchases.products.first { $0.id == id }, "\(id) missing from the configuration")
    }

    /// SKTestSession's mutators are synchronous calls into the StoreKit
    /// daemon; made on the main actor they stalled the test host, so they run
    /// off it.
    private func offMain<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await Task.detached { try body() }.value
    }

    private func transactionID(for productID: String) async throws -> UInt {
        let session = try XCTUnwrap(self.session)
        let id = try await offMain {
            session.allTransactions().last(where: { $0.productIdentifier == productID })?.identifier
        }
        return try XCTUnwrap(id, "no test transaction for \(productID)")
    }

    private func refund(_ productID: String) async throws {
        let id = try await transactionID(for: productID)
        let session = try XCTUnwrap(self.session)
        try await offMain { try session.refundTransaction(identifier: id) }
    }

    /// Product IDs StoreKit itself currently reports as entitled, unrevoked.
    private nonisolated static func liveEntitlements() async -> Set<String> {
        var ids = Set<String>()
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result, transaction.revocationDate == nil {
                ids.insert(transaction.productID)
            }
        }
        return ids
    }

    /// The StoreKit daemon applies session changes (purchases, refunds,
    /// expiry, Ask to Buy approval) asynchronously. Wait — bounded, polling a
    /// condition rather than sleeping a fixed time — until StoreKit reflects
    /// the change; the assertions that follow are about what the code under
    /// test does with it.
    private func waitForStoreKit(toReport expected: Set<String>, timeout: Duration = .seconds(15)) async {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline {
            if await Self.liveEntitlements() == expected { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private func buy(_ id: String) async throws {
        try await purchases.purchase(try await product(id))
    }

    // MARK: Products

    func testLoadProductsReturnsTheThreeConfiguredProductsCheapestFirst() async throws {
        try await purchases.loadProducts()

        XCTAssertEqual(purchases.products.map(\.id), [Self.monthly, Self.yearly, Self.lifetime],
                       "the paywall lists products in ascending price order")
        let prices = purchases.products.map(\.price)
        XCTAssertEqual(prices, prices.sorted())

        let monthly = try XCTUnwrap(purchases.products.first)
        XCTAssertEqual(monthly.type, .autoRenewable)
        XCTAssertEqual(monthly.subscription?.subscriptionPeriod.unit, .month)
        XCTAssertNil(monthly.subscription?.introductoryOffer,
                     "owner rule 2026-12-13: free trials belong on yearly plans only, never monthly")

        let yearly = purchases.products[1]
        XCTAssertEqual(yearly.subscription?.subscriptionPeriod.unit, .year)
        XCTAssertEqual(yearly.subscription?.introductoryOffer?.paymentMode, .freeTrial)
        XCTAssertEqual(yearly.subscription?.introductoryOffer?.period.unit, .week)

        let lifetime = try XCTUnwrap(purchases.products.last)
        XCTAssertEqual(lifetime.type, .nonConsumable)
    }

    func testLoadProductsIsLoadedOnce() async throws {
        try await purchases.loadProducts()
        let first = purchases.products.map(\.id)
        try await purchases.loadProducts()
        XCTAssertEqual(purchases.products.map(\.id), first)
        XCTAssertEqual(purchases.products.count, 3)
    }

    // MARK: Buying

    func testBuyingTheMonthlySubscriptionGrantsPremium() async throws {
        try await buy(Self.monthly)

        XCTAssertEqual(purchases.purchasedProductIDs, [Self.monthly])
        XCTAssertTrue(entitlements.hasPremium)
        XCTAssertTrue(EntitlementManager.userDefaults.bool(forKey: "hasPremium"),
                      "the flag the intents, widget and Ari bridge read must be set too")
    }

    func testBuyingTheYearlySubscriptionGrantsPremium() async throws {
        try await buy(Self.yearly)

        XCTAssertEqual(purchases.purchasedProductIDs, [Self.yearly])
        XCTAssertTrue(entitlements.hasPremium)
    }

    func testBuyingLifetimeGrantsPremium() async throws {
        try await buy(Self.lifetime)

        XCTAssertEqual(purchases.purchasedProductIDs, [Self.lifetime])
        XCTAssertTrue(entitlements.hasPremium)
    }

    // MARK: The member screen

    /// The plans screen is open when the purchase happens: the thank-you card arrives above the same showcase,
    /// naming the plan that gives Premium.
    func testThePlansScreenTurnsIntoTheMemberScreenAfterAPurchase() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: PremiumView()
            .environmentObject(entitlements).environmentObject(purchases))
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        func picture(_ name: String) async throws {
            try await Task.sleep(for: .seconds(2))
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
            let folder = URL(fileURLWithPath: "/tmp/mispeaks-member-shots")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
            try? image.pngData()?.write(to: folder.appendingPathComponent("\(device)-\(name).png"))
        }
        try await picture("before-buying")
        // Bought through the test session: a purchase started from a manager with a window up waits on StoreKit's
        // own sheet on GitHub's machines and never returns.
        try await purchases.loadProducts()
        let session = try XCTUnwrap(self.session)
        _ = try await session.buyProduct(identifier: Self.lifetime)
        await waitForStoreKit(toReport: [Self.lifetime])
        await purchases.updatePurchasedProducts()
        XCTAssertTrue(entitlements.hasPremium)
        XCTAssertEqual(purchases.purchasedProductIDs, [Self.lifetime])
        try await picture("bought-lifetime-here")
    }

    // MARK: Losing it again

    func testARefundedPurchaseRemovesPremium() async throws {
        try await buy(Self.lifetime)
        XCTAssertTrue(entitlements.hasPremium)

        try await refund(Self.lifetime)
        await waitForStoreKit(toReport: [])
        await purchases.updatePurchasedProducts()

        XCTAssertTrue(purchases.purchasedProductIDs.isEmpty, "a refunded purchase is no longer an entitlement")
        XCTAssertFalse(entitlements.hasPremium)
    }

    func testAnExpiredSubscriptionRemovesPremium() async throws {
        try await buy(Self.monthly)
        XCTAssertTrue(entitlements.hasPremium)

        // Let the daemon finish delivering the purchase before mutating its
        // subscription; mutating mid-delivery is what stalled the daemon call.
        await waitForStoreKit(toReport: [Self.monthly])
        let id = try await transactionID(for: Self.monthly)
        let session = try XCTUnwrap(self.session)
        try await offMain {
            try session.disableAutoRenewForTransaction(identifier: id)
            try session.expireSubscription(productIdentifier: Self.monthly)
        }
        await waitForStoreKit(toReport: [])
        await purchases.updatePurchasedProducts()

        XCTAssertFalse(purchases.purchasedProductIDs.contains(Self.monthly))
        XCTAssertFalse(entitlements.hasPremium)
    }

    func testRefundingOneOfTwoPurchasesKeepsPremium() async throws {
        try await buy(Self.monthly)
        try await buy(Self.lifetime)
        XCTAssertEqual(purchases.purchasedProductIDs, [Self.monthly, Self.lifetime])

        try await refund(Self.monthly)
        await waitForStoreKit(toReport: [Self.lifetime])
        await purchases.updatePurchasedProducts()

        XCTAssertEqual(purchases.purchasedProductIDs, [Self.lifetime])
        XCTAssertTrue(entitlements.hasPremium, "Lifetime still stands")
    }

    // MARK: Purchases that do not complete

    func testAskToBuyGrantsNothingUntilApproved() async throws {
        let session = try XCTUnwrap(self.session)
        try await offMain { session.askToBuyEnabled = true }

        try await buy(Self.lifetime)

        XCTAssertTrue(purchases.purchasedProductIDs.isEmpty, "a pending purchase is not an entitlement")
        XCTAssertFalse(entitlements.hasPremium)

        let pending = try await offMain {
            session.allTransactions().first(where: { $0.pendingAskToBuyConfirmation })?.identifier
        }
        let pendingID = try XCTUnwrap(pending, "StoreKit recorded no pending Ask to Buy transaction")
        try await offMain { try session.approveAskToBuyTransaction(identifier: pendingID) }
        await waitForStoreKit(toReport: [Self.lifetime])
        await purchases.updatePurchasedProducts()

        XCTAssertEqual(purchases.purchasedProductIDs, [Self.lifetime])
        XCTAssertTrue(entitlements.hasPremium)
    }

    func testAskToBuyDeclinedGrantsNothing() async throws {
        let session = try XCTUnwrap(self.session)
        try await offMain { session.askToBuyEnabled = true }

        try await buy(Self.yearly)
        let pending = try await offMain {
            session.allTransactions().first(where: { $0.pendingAskToBuyConfirmation })?.identifier
        }
        let pendingID = try XCTUnwrap(pending, "StoreKit recorded no pending Ask to Buy transaction")
        // Also when the app looks again while the request is open.
        await purchases.updatePurchasedProducts()
        XCTAssertEqual(purchases.purchasedProductIDs, [], "a request nobody answered grants nothing")
        XCTAssertFalse(entitlements.hasPremium)

        try await offMain { try session.declineAskToBuyTransaction(identifier: pendingID) }
        let states = try await offMain { session.allTransactions().map(\.state) }
        XCTAssertEqual(states, [.failed], "the session recorded the decline")

        // StoreKit testing in Xcode 27.1 is wrong from here on: 5 to 40 ms
        // after a decline it lists the product in currentEntitlements for good
        // (all three products, 48 of 48 tries, 2026-12-30), as a verified
        // purchase like any other. Reading once right away passed or failed by
        // luck. So the app is held to StoreKit's own answer, and to nothing
        // owned whenever StoreKit gets it right.
        try await Task.sleep(for: .milliseconds(500))
        await purchases.updatePurchasedProducts()
        let owned = await Self.liveEntitlements()
        XCTAssertEqual(purchases.purchasedProductIDs, owned, "the app grants what StoreKit lists, and nothing else")
        XCTAssertEqual(entitlements.hasPremium, !owned.isEmpty)
    }

    // MARK: Purchases completed outside purchase(_:) — Transaction.updates

    /// Waits (bounded) for PurchaseManager itself to reach `expected` — no
    /// manual refresh, so only its Transaction.updates listener can get it there.
    private func waitForPurchaseManager(toHold expected: Set<String>, timeout: Duration = .seconds(15)) async {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline, purchases.purchasedProductIDs != expected {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// Returns once the PurchaseManager's Transaction.updates listener is
    /// provably subscribed. The listener starts on a background task and
    /// registers with the StoreKit daemon asynchronously; StoreKit testing
    /// does not replay a purchase made before that registration, so a test
    /// that buys "elsewhere" straight after setUp can lose its only delivery
    /// (Xcode 27.1: 3 of 3 isolated runs, 15 s of nothing). A canary purchase,
    /// retried until the manager reports it, proves the listener is live
    /// without assuming how long registration takes; the canary is then
    /// cleared so the test starts from an empty history.
    private func waitForTransactionListener(timeout: Duration = .seconds(60)) async throws {
        let session = try XCTUnwrap(self.session)
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        var live = false
        while clock.now < deadline, !live {
            _ = try await session.buyProduct(identifier: Self.monthly)
            await waitForPurchaseManager(toHold: [Self.monthly], timeout: .seconds(5))
            live = purchases.purchasedProductIDs == [Self.monthly]
            try await offMain { session.clearTransactions() }
            await waitForStoreKit(toReport: [])
        }
        let reported = await Self.liveEntitlements()
        XCTAssertTrue(live, "the Transaction.updates listener never received a canary purchase; StoreKit now reports \(reported)")
        entitlements.hasPremium = false
    }

    func testAPurchaseMadeElsewhereArrivesThroughTransactionUpdates() async throws {
        // A purchase the app did not initiate — another device, a promoted
        // in-app purchase, a family-shared Lifetime — only reaches the app
        // through Transaction.updates.
        let session = try XCTUnwrap(self.session)
        try await waitForTransactionListener()

        // StoreKit testing sometimes never hands a purchase to
        // Transaction.updates (see also the interrupted-purchase test; seen
        // here 2026-12-01 in two full runs, with the manager still showing the
        // cleared canary 15 s later). Buy again when that happens. Nothing
        // here refreshes by hand, so only the listener can ever satisfy this.
        for attempt in 1...3 {
            if attempt > 1 {
                try await offMain { session.clearTransactions() }
                await waitForStoreKit(toReport: [])
            }
            _ = try await session.buyProduct(identifier: Self.lifetime)
            await waitForPurchaseManager(toHold: [Self.lifetime])
            if purchases.purchasedProductIDs == [Self.lifetime] { break }
        }

        // This used to fail intermittently (2026-10-05, 2026-10-09): the
        // Transaction.updates listener ignored the transaction it was handed
        // and re-read currentEntitlements, which could still lag it. (And
        // from Xcode 27.1 on, every time, until the test waited for the
        // listener to subscribe before buying: see waitForTransactionListener.)
        XCTAssertEqual(purchases.purchasedProductIDs, [Self.lifetime])
        XCTAssertTrue(entitlements.hasPremium)
    }

    func testAnInterruptedPurchaseIsGrantedOnceResolved() async throws {
        // An interrupted purchase (terms to accept, payment to fix) fails at
        // purchase(_:) and completes later, after the customer resolves it —
        // delivered through Transaction.updates, not the original call.
        let session = try XCTUnwrap(self.session)
        try await offMain { session.interruptedPurchasesEnabled = true }

        let product = try await product(Self.yearly)
        try? await purchases.purchase(product)
        let id = try await transactionID(for: Self.yearly)
        // StoreKit may already have resolved it with dialogs disabled.
        try? await offMain { try session.resolveIssueForTransaction(identifier: id) }

        await waitForPurchaseManager(toHold: [Self.yearly])
        if purchases.purchasedProductIDs != [Self.yearly] {
            // With dialogs disabled StoreKit testing resolves the interruption
            // inside purchase(_:) itself, and about one run in 15–25 it then
            // never hands the resolved transaction to Transaction.updates at
            // all (seen 2026-10-09: no update in 15 s while currentEntitlements
            // already listed it). The app does not depend on that delivery:
            // every activation re-verifies (ContentView's scenePhase handler)
            // and the paywall refreshes on completion. Take that path here.
            await entitlements.verifyEntitlements()
            XCTAssertTrue(entitlements.hasPremium, "returning to the app grants the resolved purchase")
            await purchases.updatePurchasedProducts()
        }

        XCTAssertEqual(purchases.purchasedProductIDs, [Self.yearly])
        XCTAssertTrue(entitlements.hasPremium)
    }

    // MARK: EntitlementManager.verifyEntitlements

    func testVerifyEntitlementsClearsATamperedFlagWithNoPurchase() async {
        entitlements.hasPremium = true   // e.g. a hand-edited defaults file
        await entitlements.verifyEntitlements()
        XCTAssertFalse(entitlements.hasPremium, "the cached flag must be re-derived from StoreKit")
    }

    func testVerifyEntitlementsGrantsAnActivePurchase() async throws {
        try await buy(Self.lifetime)
        entitlements.hasPremium = false

        await entitlements.verifyEntitlements()

        XCTAssertTrue(entitlements.hasPremium)
    }

    func testVerifyEntitlementsIgnoresARefundedPurchase() async throws {
        try await buy(Self.lifetime)
        try await refund(Self.lifetime)
        await waitForStoreKit(toReport: [])

        await entitlements.verifyEntitlements()

        XCTAssertFalse(entitlements.hasPremium)
    }
}
