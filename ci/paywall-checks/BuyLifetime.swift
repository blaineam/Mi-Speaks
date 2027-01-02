/// Capture-only, appended to the released build's purchase tests: lifetime is bought inside the app's process (a UI test
/// runner's StoreKit session does not reach the app) and read by that build's own manager. The session is reset off the
/// main actor and seen to be empty first. The transaction is left in place for the launches after it.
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
        // Bought through the test session, not the manager: in a fresh process StoreKit's purchase() waited on the
        // machines here until the run was stopped.
        _ = try await session.buyProduct(identifier: "Mi_Speaks.Premium_Lifetime")
        // StoreKit applies it asynchronously. The released build's manager then reads it, as it does at launch.
        for _ in 0..<600 {
            if await Self.owned().contains("Mi_Speaks.Premium_Lifetime") { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let owned = await Self.owned()
        XCTAssertTrue(owned.contains("Mi_Speaks.Premium_Lifetime"), "the purchase is not in current entitlements: \(owned)")
        let entitlements = EntitlementManager()
        let purchases = PurchaseManager(entitlementManager: entitlements)
        await purchases.updatePurchasedProducts()
        XCTAssertTrue(entitlements.hasPremium)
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
