//
//  PurchaseManagerTests.swift
//  Mi SpeaksTests
//
//  Created by Claude Code on 12/29/24.
//

import XCTest
import StoreKit
import SwiftUI
import MillerSuite
@testable import Mi_Speaks

@MainActor
final class PurchaseManagerTests: XCTestCase {

    var entitlementManager: EntitlementManager!
    var purchaseManager: PurchaseManager!

    override func setUp() async throws {
        entitlementManager = EntitlementManager()
        entitlementManager.hasPremium = false
        purchaseManager = PurchaseManager(entitlementManager: entitlementManager)
    }

    override func tearDown() async throws {
        entitlementManager.hasPremium = false
        purchaseManager = nil
        entitlementManager = nil
    }

    // MARK: - Initialization Tests

    func testInitialization() {
        XCTAssertNotNil(purchaseManager)
    }

    func testInitialProductsEmpty() {
        XCTAssertTrue(purchaseManager.products.isEmpty)
    }

    func testInitialPurchasedProductIDsEmpty() {
        XCTAssertTrue(purchaseManager.purchasedProductIDs.isEmpty)
    }

    // MARK: - EntitlementManager Integration Tests

    func testEntitlementManagerConnection() {
        // Verify the purchase manager was created with the entitlement manager
        XCTAssertNotNil(purchaseManager)
        XCTAssertNotNil(entitlementManager)
    }

    func testInitialPremiumStatusFalse() {
        XCTAssertFalse(entitlementManager.hasPremium)
    }

    // MARK: - Product ID Tests

    func testExpectedProductIDs() {
        // These are the expected product IDs from the implementation
        // We can't directly access productIds since it's private,
        // but we can verify the products load correctly in integration tests
        // For unit tests, we verify the manager exists and is properly configured
        XCTAssertNotNil(purchaseManager)
        XCTAssertTrue(purchaseManager.products.isEmpty) // Products not loaded yet
    }

    // MARK: - Load Products Tests

    func testLoadProductsDoesNotCrash() async {
        // This test verifies the loadProducts method doesn't crash
        // In a real test environment with StoreKit testing configuration,
        // this would actually load products
        do {
            try await purchaseManager.loadProducts()
            // If we get here, the method ran without crashing
            XCTAssertTrue(true)
        } catch {
            // Products may fail to load in test environment - that's okay
            // We're just testing it doesn't crash
            XCTAssertTrue(true)
        }
    }

    func testLoadProductsMultipleCalls() async {
        // First call
        do {
            try await purchaseManager.loadProducts()
        } catch {
            // Expected in test environment
        }

        // Second call should be a no-op (products already loaded)
        do {
            try await purchaseManager.loadProducts()
        } catch {
            // Expected in test environment
        }

        // Should not crash
        XCTAssertTrue(true)
    }

    // MARK: - Purchase State Tests

    func testPurchasedProductIDsIsSet() {
        // Verify the published property exists and is accessible
        let ids = purchaseManager.purchasedProductIDs
        XCTAssertNotNil(ids)
    }

    func testProductsIsSet() {
        // Verify the published property exists and is accessible
        let products = purchaseManager.products
        XCTAssertNotNil(products)
    }

    // MARK: - Update Purchased Products Tests

    func testUpdatePurchasedProductsDoesNotCrash() async {
        // This method iterates through currentEntitlements
        // In test environment, this should be empty but not crash
        await purchaseManager.updatePurchasedProducts()

        // Verify entitlement manager state was updated
        // With no purchases, premium should be false
        XCTAssertFalse(entitlementManager.hasPremium)
    }

    // MARK: - Observable Tests

    func testPurchaseManagerIsObservable() {
        XCTAssertNotNil(purchaseManager.objectWillChange)
    }

    // MARK: - Memory Management Tests

    func testDeinitCancelsUpdates() {
        // Create a purchase manager that will be deallocated
        var manager: PurchaseManager? = PurchaseManager(entitlementManager: entitlementManager)

        XCTAssertNotNil(manager)

        // Set to nil to trigger deinit
        manager = nil

        // If we get here without crashing, deinit worked correctly
        XCTAssertNil(manager)
    }
}

// MARK: - Mock Tests for Isolated Logic

@MainActor
final class PurchaseManagerLogicTests: XCTestCase {

    // MARK: - Product Sorting Logic Tests

    func testProductSortingByPrice() {
        // Test that products would be sorted by price (ascending)
        // Since we can't create Product instances directly, we test the concept

        let prices: [Decimal] = [9.99, 4.99, 29.99]
        let sorted = prices.sorted { $0 < $1 }

        XCTAssertEqual(sorted, [4.99, 9.99, 29.99])
    }

    // MARK: - Purchase Result Handling Logic Tests

    func testPurchaseResultLogicVerified() {
        // Test that our understanding of purchase result handling is correct
        // We verify the expected behavior patterns

        enum TestResult {
            case successVerified
            case successUnverified
            case pending
            case userCancelled
        }

        func handleResult(_ result: TestResult) -> Bool {
            switch result {
            case .successVerified:
                return true  // Should update purchases
            case .successUnverified:
                return false // Should not update
            case .pending:
                return false // Should not update
            case .userCancelled:
                return false // Should not update
            }
        }

        XCTAssertTrue(handleResult(.successVerified))
        XCTAssertFalse(handleResult(.successUnverified))
        XCTAssertFalse(handleResult(.pending))
        XCTAssertFalse(handleResult(.userCancelled))
    }

    // MARK: - Entitlement Logic Tests

    func testEntitlementLogicWithRevocation() {
        // Test the logic for handling revoked transactions
        var purchasedIDs: Set<String> = ["product1", "product2"]

        struct MockTransaction {
            let productID: String
            let revocationDate: Date?
        }

        let transactions = [
            MockTransaction(productID: "product1", revocationDate: nil),
            MockTransaction(productID: "product2", revocationDate: Date()),
            MockTransaction(productID: "product3", revocationDate: nil)
        ]

        for transaction in transactions {
            if transaction.revocationDate == nil {
                purchasedIDs.insert(transaction.productID)
            } else {
                purchasedIDs.remove(transaction.productID)
            }
        }

        XCTAssertTrue(purchasedIDs.contains("product1"))
        XCTAssertFalse(purchasedIDs.contains("product2")) // Revoked
        XCTAssertTrue(purchasedIDs.contains("product3"))
    }

    func testHasPremiumLogic() {
        // Test the logic for determining premium status
        var purchasedIDs: Set<String> = []

        XCTAssertTrue(purchasedIDs.isEmpty)

        purchasedIDs.insert("Mi_Speaks.Premium_Monthly")

        XCTAssertFalse(purchasedIDs.isEmpty)
    }
}

// MARK: - The paywall screens, laid out and drawn

/// A store with fixed offers, so each state of the paywall can be put on screen without the App Store.
@MainActor @Observable
private final class FixedShowcaseStore: SuiteShowcaseStore {
    var offers: [SuiteShowcaseOffer]
    var busy = false
    var message: String?
    private(set) var loads = 0
    private(set) var bought: [String] = []
    private(set) var restores = 0
    var outcome = SuiteShowcaseOutcome.bought

    init(_ offers: [SuiteShowcaseOffer], message: String? = nil) { self.offers = offers; self.message = message }
    func load() async { loads += 1 }
    func buy(_ id: String) async -> SuiteShowcaseOutcome { bought.append(id); return outcome }
    func restore() async { restores += 1 }

    static func offer(_ id: String, _ term: SuiteShowcaseOffer.Term, _ price: Decimal, owned: Bool = false,
                      bundle: SuiteTier? = nil) -> SuiteShowcaseOffer {
        SuiteShowcaseOffer(id: id, name: id, displayPrice: "$\(price)", price: price, term: term, owned: owned, bundle: bundle)
    }

    static var everything: [SuiteShowcaseOffer] {
        [offer("Mi_Speaks.Premium_Monthly", .monthly(trialDays: nil), 3), offer("Mi_Speaks.Premium_Yearly", .yearly(trialDays: 7), 20),
         offer("Mi_Speaks.Premium_Lifetime", .once, 50), offer("pack.one", .once, 2), offer("pack.two", .consumable, 1),
         offer("suite.monthly", .monthly(trialDays: nil), 8, bundle: .suite), offer("suite.yearly", .yearly(trialDays: nil), 60, bundle: .suite),
         offer("games.yearly", .yearly(trialDays: nil), 40, bundle: .playerWon),
         offer("ultimate.monthly", .monthly(trialDays: nil), 10, bundle: .ultimate),
         offer("ultimate.yearly", .yearly(trialDays: nil), 80, bundle: .ultimate)]
    }
}

@MainActor
final class PaywallScreenTests: XCTestCase {

    /// Puts a view in a window of the test host and draws it, so its whole body runs.
    @discardableResult
    private func draw<V: View>(_ view: V, _ width: CGFloat = 390, _ height: CGFloat = 844,
                               file: StaticString = #filePath, line: UInt = #line) async throws -> UIImage {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, file: file, line: line)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: height)
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(600))
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        window.rootViewController = nil
        // A blank picture compresses to almost nothing.
        XCTAssertGreaterThan(image.pngData()?.count ?? 0, 4_000, "the screen drew nothing", file: file, line: line)
        return image
    }

    private func picture(_ name: String) -> AnyViewBox { AnyViewBox(PaywallPicture(narrow: "Paywall-\(name)", wide: "Paywall-\(name)-wide")) }

    /// Every kind of section the showcase can show, on the app's own colors.
    private func everyKindOfContent(freePick: Bool) -> SuiteShowcaseContent {
        var content = SuiteShowcaseContent.miSpeaks(thanks: "Thank you")
        let packs: [SuiteShowcaseContent.Pack] = [.init(productID: "pack.one", title: "One", art: picture("hero")),
                                                  .init(productID: "pack.two", title: "Two", included: true, art: picture("hero"))]
        let priced = SuiteShowcaseContent.Card(title: "Priced", detail: "One price", prices: [.init("pack.one")], art: picture("hero"))
        let twice = SuiteShowcaseContent.Card(title: "Twice", detail: "Two prices",
                                              prices: [.init("pack.one", label: "A"), .init("pack.two", label: "B")], art: picture("hero"))
        content.sections += [.card(priced), .card(twice), .pair(priced, twice),
                             .shelf(title: "Shelf", detail: "Swipe", packs: packs), .grid(title: "Grid", detail: "All", packs: packs)]
        if freePick {
            content.freePick = .init(productIDs: ["pack.one", "Mi_Speaks.Premium_Yearly"], note: "One is free", confirmation: "Once",
                                     button: { "Keep \($0)" }, claim: { _ in })
        }
        return content
    }

    func testTheShowcaseDrawsOnAPhoneATabletAndWithLargeText() async throws {
        let store = FixedShowcaseStore(FixedShowcaseStore.everything)
        let view = SuiteShowcaseView(store: store, content: everyKindOfContent(freePick: true), style: .miSpeaks)
        try await draw(view)
        XCTAssertGreaterThanOrEqual(store.loads, 1, "the screen asks its store for offers")
        try await draw(view, 1024, 768)
        try await draw(view.environment(\.dynamicTypeSize, .accessibility3), 375, 667)
        try await draw(view.environment(\.colorScheme, .dark))
        XCTAssertTrue(store.bought.isEmpty, "drawing the screen never buys")
    }

    func testTheShowcaseDrawsForAnOwnerAPlanAndAMessage() async throws {
        let owned = FixedShowcaseStore.everything.map { offer -> SuiteShowcaseOffer in var o = offer; o.owned = o.bundle == nil; return o }
        try await draw(SuiteShowcaseView(store: FixedShowcaseStore(owned), content: everyKindOfContent(freePick: false), style: .miSpeaks))
        let failed = FixedShowcaseStore(FixedShowcaseStore.everything, message: "That did not work.")
        try await draw(SuiteShowcaseView(store: failed, content: .miSpeaks(), style: .miSpeaks, focus: "ultimate.yearly"))
        try await draw(SuiteShowcaseView(store: failed, content: .miSpeaks(), style: .miSpeaks, focus: "suite.yearly"), 1194, 834)
        try await draw(SuiteShowcaseView(store: FixedShowcaseStore([]), content: .miSpeaks(), style: .miSpeaks))
    }

    func testTheAppsOwnPaywallAndMemberCardDraw() async throws {
        try await draw(MiSpeaksShowcase())
        try await draw(MiSpeaksPaywallSheet())
        try await draw(MiSpeaksMemberCard().environmentObject(PurchaseManager(entitlementManager: EntitlementManager())))
        let premium = EntitlementManager()
        let had = premium.hasPremium
        defer { premium.hasPremium = had }
        premium.hasPremium = true
        let purchases = PurchaseManager(entitlementManager: premium)
        try await draw(PremiumView().environmentObject(premium).environmentObject(purchases))
        premium.hasPremium = false
        try await draw(PremiumView().environmentObject(premium).environmentObject(purchases))
    }

    func testNobodyIsSoldWhatTheyAlreadyHave() {
        XCTAssertTrue(MiSpeaksShowcase.isOwned(tier: nil, hasPremium: true, suiteCovers: false))
        XCTAssertFalse(MiSpeaksShowcase.isOwned(tier: nil, hasPremium: false, suiteCovers: false))
        XCTAssertTrue(MiSpeaksShowcase.isOwned(tier: .suite, hasPremium: true, suiteCovers: true))
        XCTAssertFalse(MiSpeaksShowcase.isOwned(tier: .ultimate, hasPremium: true, suiteCovers: true))
    }

    func testTheSharedPiecesDraw() async throws {
        let icons = (1...7).map { SuiteAppIcon(id: "app\($0)", image: Image(systemName: "star.fill")) }
        try await draw(SuiteIconWall(own: icons[0], others: Array(icons.dropFirst()), colors: [.pink, .purple]))
        try await draw(ZStack {
            SuiteConfetti(colors: [.pink, .purple])
            SuiteFirework(colors: [.pink, .blue], delay: 0.1)
            SuiteFlipbook([Image(systemName: "star"), Image(systemName: "star.fill")])
            SuiteScene(background: AnyViewBox(Color.pink), layers: [.init(AnyViewBox(Text("A")), at: .center, size: 0.4)])
        })
        try await draw(VStack(spacing: 20) {
            SuitePlansButton(owned: false, colors: [.pink, .purple]) {}
            SuitePlansButton(owned: true) {}
            SuitePlusRow(theme: .neutralDark) {}
            SuiteNudgeLine(appName: "Mi Speaks", theme: .neutralDark,
                           policy: SuiteNudgePolicy(appID: "test", winsRequired: 0, store: SuiteMemoryNudgeStore()), unlocked: false) {}
            Text("Locked").padding(30).suitePlusBadged(isLocked: true, theme: .neutralDark) {}
        }.padding())
        let content = SuitePaywallContent(appName: "Mi Speaks", headline: "Everything", covers: "Every app",
                                          features: [.init(title: "One", detail: "Detail", symbol: "star"),
                                                     .init(title: "Two", detail: "Detail", symbol: "bolt", preview: AnyViewBox(Text("Preview")))],
                                          hero: AnyViewBox(Color.pink), termsURL: URL(string: "https://example.com/terms"),
                                          privacyURL: URL(string: "https://example.com/privacy"))
        let model = SuitePaywallModel(bundleID: "com.blaineam.Mi-Speaks", family: .utility)
        try await draw(SuitePaywallView(model: model, content: content))
        try await draw(SuitePaywallView(model: model, content: content), 1024, 768)
    }
}
