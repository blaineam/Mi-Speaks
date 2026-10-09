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

    init(entitlementManager: EntitlementManager) {
        self.entitlementManager = entitlementManager
        super.init()
        #if DEBUG
        if UITestMode.isActive { return }   // no StoreKit in UI tests
        #endif
        self.updates = observeTransactionUpdates()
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
            await self.updatePurchasedProducts()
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

    func updatePurchasedProducts() async {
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

        self.purchasedProductIDs = activeProductIDs
        // The gated screenshot flow stages Premium on a simulator with no
        // purchases; without this, a slow StoreKit enumeration landed after
        // staging and switched Premium off mid-capture (the voice picker
        // showed the paywall note). Simulator-only — see
        // ScreenshotMode.grantsPremium.
        self.entitlementManager.hasPremium =
            !self.purchasedProductIDs.isEmpty || ScreenshotMode.grantsPremium
    }

    private func observeTransactionUpdates() -> Task<Void, Never> {
        Task(priority: .background) { [weak self] in
            for await _ in Transaction.updates {
                await self?.updatePurchasedProducts()
            }
        }
    }
}
