
/// Capture-only, appended to the released build's purchase tests: its own manager buys lifetime inside the app's process
/// (a UI test runner's StoreKit session does not reach the app). The transaction is left in place for the launches after it.
@MainActor
final class BuyLifetime: XCTestCase {
    func testBuy() async throws {
        let session = try SKTestSession(configurationFileNamed: "Mi Speaks")
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        let entitlements = EntitlementManager()
        let purchases = PurchaseManager(entitlementManager: entitlements)
        try await Task.sleep(for: .seconds(2))
        _ = try await session.buyProduct(identifier: "Mi_Speaks.Premium_Lifetime")
        for _ in 0..<600 where !entitlements.hasPremium { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(entitlements.hasPremium)
        withExtendedLifetime(purchases) {}
    }
}
