//
//  PurchaseManager.swift
//  Step10
//
//  Created by Josh Holtz on 9/19/22.
//

import Foundation
import StoreKit

@MainActor
class PurchaseManager: NSObject, ObservableObject {

    private let productIds = [
        "Mi_Speaks.Premium_Monthly",
        "Mi_Speaks.Premium_Yearly",
        "Mi_Speaks.Premium_Lifetime"
    ]

    @Published
    private(set) var products: [Product] = []
    @Published
    private(set) var purchasedProductIDs = Set<String>()

    private let entitlementManager: EntitlementManager
    private var productsLoaded = false
    private var updates: Task<Void, Never>? = nil

    /// `observesTransactionUpdates` is false only for the app instance that
    /// hosts the unit tests (see MiSpeaksApp): its listener would take and
    /// finish the StoreKit test session's transactions before the
    /// PurchaseManager under test could see them.
    init(entitlementManager: EntitlementManager, observesTransactionUpdates: Bool = true) {
        self.entitlementManager = entitlementManager
        super.init()
        #if DEBUG
        if UITestMode.isActive { return }   // no StoreKit in UI tests
        #endif
        if observesTransactionUpdates {
            self.updates = observeTransactionUpdates()
        }
    }

    deinit {
        self.updates?.cancel()
    }

    func loadProducts() async throws {
        guard !self.productsLoaded else { return }
        self.products = try await Product.products(for: productIds).sorted(by: { a, b in
            a.price < b.price
        })
        self.productsLoaded = true
    }

    func purchase(_ product: Product) async throws {
        let result = try await product.purchase()

        switch result {
        case let .success(.verified(transaction)):
            // Successful purchase
            await transaction.finish()
            await self.updatePurchasedProducts(delivered: transaction)
        case .success(.unverified(_, let verificationError)):
            // Transaction could not be verified — log for diagnostics but do not grant entitlement
            Swift.print("Unverified transaction: \(verificationError.localizedDescription)")
            await self.updatePurchasedProducts()
        case .pending:
            // Transaction waiting on SCA (Strong Customer Authentication) or
            // approval from Ask to Buy
            break
        case .userCancelled:
            // ^^^
            break
        @unknown default:
            break
        }
    }

    /// Re-read the active entitlements. `delivered` is a verified transaction
    /// StoreKit just handed over (a purchase, or a Transaction.updates
    /// delivery): `currentEntitlements` can still lag it, and with nothing
    /// to trigger another refresh a purchase made elsewhere (or an
    /// interrupted one resolved later) stayed locked until the next launch —
    /// and a refund stayed granted. Its own state is applied on top.
    func updatePurchasedProducts(delivered: Transaction? = nil) async {
        #if DEBUG
        if UITestMode.isActive {
            self.entitlementManager.hasPremium = UITestMode.grantsPremium
            return
        }
        #endif
        // Clear the set first so expired subscriptions that no longer appear
        // in currentEntitlements are properly removed.
        var activeProductIDs = Set<String>()

        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result else {
                continue
            }

            if transaction.revocationDate == nil {
                activeProductIDs.insert(transaction.productID)
            }
        }

        if let delivered {
            if Self.isActive(delivered) {
                activeProductIDs.insert(delivered.productID)
            } else {
                activeProductIDs.remove(delivered.productID)
            }
        }

        self.purchasedProductIDs = activeProductIDs
        // The gated screenshot flow stages Premium on a simulator with no
        // purchases; without this, a slow StoreKit enumeration landed after
        // staging and switched Premium off mid-capture (the voice picker
        // showed the paywall note). Simulator-only — see
        // ScreenshotMode.grantsPremium.
        // Premium is the app's own purchase OR a Miller Suite / Ultimate subscription that covers this app.
        // Neither revokes the other.
        self.entitlementManager.hasPremium =
            !self.purchasedProductIDs.isEmpty || ScreenshotMode.grantsPremium || MiSpeaksSuite.cachedCovers
    }

    /// Whether a transaction grants its product right now.
    nonisolated static func isActive(_ transaction: Transaction, now: Date = Date()) -> Bool {
        guard transaction.revocationDate == nil, !transaction.isUpgraded else { return false }
        if let expiration = transaction.expirationDate { return expiration > now }
        return true
    }

    private func observeTransactionUpdates() -> Task<Void, Never> {
        // Not at background priority: on a busy device that work can wait for
        // minutes, and an approved or restored purchase would stay locked.
        Task { [weak self] in
            for await result in Transaction.updates {
                guard case .verified(let transaction) = result else {
                    await self?.updatePurchasedProducts()
                    continue
                }
                // Finished, or StoreKit hands it over again on every launch.
                await transaction.finish()
                await self?.updatePurchasedProducts(delivered: transaction)
            }
        }
    }
}
