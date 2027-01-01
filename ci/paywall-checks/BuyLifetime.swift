/// Capture-only, appended to the released build's purchase tests: its own manager buys lifetime inside the app's process
/// (a UI test runner's StoreKit session does not reach the app), the same way that build's own passing purchase tests do:
/// the session is reset off the main actor and seen to be empty before the manager buys. The transaction is left in place
/// for the launches after it.
@MainActor
final class BuyLifetime: XCTestCase {
    func testBuy() async throws {
        let session = try SKTestSession(configurationFileNamed: "Mi Speaks")
        try await Task.detached {
            session.resetToDefaultState()
            session.disableDialogs = true
            session.clearTransactions()
        }.value
        for _ in 0..<150 {
            if await Self.owned().isEmpty { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let entitlements = EntitlementManager()
        entitlements.hasPremium = false
        let purchases = PurchaseManager(entitlementManager: entitlements)
        try await purchases.loadProducts()
        let lifetime = try XCTUnwrap(purchases.products.first { $0.id == "Mi_Speaks.Premium_Lifetime" })
        try await purchases.purchase(lifetime)
        XCTAssertTrue(entitlements.hasPremium)
        // StoreKit applies a purchase asynchronously; the launches after this one need to find it.
        for _ in 0..<600 {
            if await Self.owned().contains(lifetime.id) { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let owned = await Self.owned()
        XCTAssertTrue(owned.contains(lifetime.id), "the purchase is not in current entitlements: \(owned)")
        withExtendedLifetime(session) {}
    }

    private nonisolated static func owned() async -> Set<String> {
        var ids = Set<String>()
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result, transaction.revocationDate == nil { ids.insert(transaction.productID) }
        }
        return ids
    }
}
