//
//  PremiumView.swift
//  Mi Speaks
//
//  Created by Blaine Miller on 7/17/23.
//


import SwiftUI
import PhotosUI
import StoreKit

struct PremiumView: View {
    
    
    @EnvironmentObject
    private var entitlementManager: EntitlementManager
    
    @EnvironmentObject
    private var purchaseManager: PurchaseManager
    
    var body: some View {
        VStack(spacing: 20) {
                Spacer()
                HStack{
                    Image(
                        uiImage: #imageLiteral(resourceName: "Logo.png")).resizable().scaledToFit()
                        .frame(maxWidth: 75)
                    Text("Premium")
                        .font(.largeTitle)
                        .fontWeight(.black)
                }

                Text("Unlock every feature of Mi Speaks with Premium")
                    .multilineTextAlignment(.center)
                Spacer()
                VStack(alignment: .leading) {
                    HStack {
                        Image(systemName: "checkmark.seal.fill").frame(width: 75)
                        Text("Unlimited Text Length")
                    }
                    Divider()
                    HStack {
                        Image(systemName: "checkmark.seal.fill").frame(width: 75)
                        Text("Share Spoken Audio")
                    }
                    Divider()
                    HStack {
                        Image(systemName: "checkmark.seal.fill").frame(width: 75)
                        Text("Faster Speech with Turbo")
                    }
                }
                Spacer()
            
                if entitlementManager.hasPremium {
                    Text("Thank you for purchasing Premium!")
                } else {
                ForEach(self.purchaseManager.products) { product in
                    Button {
                        Task {
                            do {
                                try await purchaseManager.purchase(product)
                            } catch {
                                print(error)
                            }
                        }
                    } label: {
                        VStack(alignment: .leading) {
                            HStack {
                                Text(product.displayName).font(.title).foregroundColor(.primary)
                                Spacer()
                                Text(product.displayPrice).font(.body).foregroundColor(.primary)
                            }
                            Divider()
                            Text(product.description).font(.caption).foregroundColor(.secondary)
                        }
                        .padding()
                        .background(.background)
                        .cornerRadius(20)
                        .overlay(
                            RoundedRectangle(cornerRadius: 20)
                            .stroke(.accent, lineWidth: 5)
                        )
                    }
                }

                Button {
                    Task {
                        do {
                            try await AppStore.sync()
                        } catch {
                            print(error)
                        }
                    }
                } label: {
                    Text("Restore Purchases")
                }
            }
        }
        .padding(20)
        .task {
            Task {
                do {
                    try await purchaseManager.loadProducts()
                } catch {
                    print(error)
                }
            }
        }
//                SubscriptionStoreView(productIDs:  [
//                    "Mi_Speaks.Premium_Monthly",
//                    "Mi_Speaks.Premium_Yearly",
//                    "Mi_Speaks.Premium_Lifetime"
//                ]) {
//                    VStack {
//                        Spacer()
//                        HStack{
//                            Image(
//                                uiImage: #imageLiteral(resourceName: "Logo.png")).resizable().scaledToFit()
//                                .frame(maxWidth: 75)
//                            Text("Premium")
//                                .font(.largeTitle)
//                                .fontWeight(.black)
//                        }
//
//                        Text("Unlock every feature of Mi Speaks with Premium")
//                            .multilineTextAlignment(.center)
//                        Spacer()
//                        VStack(alignment: .leading) {
//                            HStack {
//                                Image(systemName: "checkmark.seal.fill").frame(width: 75)
//                                Text("Unlimited Text Length")
//                            }
//                            Divider()
//                            HStack {
//                                Image(systemName: "checkmark.seal.fill").frame(width: 75)
//                                Text("Share Spoken Audio")
//                            }
//                            Divider()
//                            HStack {
//                                Image(systemName: "checkmark.seal.fill").frame(width: 75)
//                                Text("Faster Speech with Turbo")
//                            }
//                        }
//                        Spacer()
//                    }
//                    .foregroundStyle(.white)
//                    .containerBackground(.blue.gradient, for: .subscriptionStore)
//                }
//                .storeButton(.visible, for: .restorePurchases, .redeemCode)
//                .subscriptionStoreControlStyle(.prominentPicker)
//                .onInAppPurchaseStart { product in
//                    print("User has started buying \(product.id)")
//                }
//                .onInAppPurchaseCompletion { product, result in
//                    if case .success(.success(let transaction)) = result {
//                        self.purchased = true
//                        print("Purchased successfully: \(transaction.signedDate)")
//                    } else {
//                        print("Something else happened")
//                    }
//                }
    }
}
