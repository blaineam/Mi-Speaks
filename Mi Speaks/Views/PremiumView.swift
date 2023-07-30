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
        ScrollView {
            VStack(spacing:7) {
                Spacer()
                HStack{
                    Image(
                        uiImage: #imageLiteral(resourceName: "Logo.png")).resizable().scaledToFit()
                        .frame(maxWidth: 75)
                    Text("Premium")
                        .font(.largeTitle)
                }
                
                Text("Unlock every feature of Mi Speaks with Premium")
                    .multilineTextAlignment(.center)
                Spacer()
                VStack(alignment: .leading) {
                    HStack {
                        Image(systemName: "checkmark.seal.fill").frame(width: 75)
                            .foregroundColor(.accentColor)
                        Text("Unlimited Text Length")
                    }
                    Divider()
                    HStack {
                        Image(systemName: "checkmark.seal.fill").frame(width: 75)
                            .foregroundColor(.accentColor)
                        Text("Saved Speeches with Playback Positions")
                    }
                    Divider()
                    HStack {
                        Image(systemName: "checkmark.seal.fill").frame(width: 75)
                            .foregroundColor(.accentColor)
                        Text("Share Spoken Audio")
                    }
                    Divider()
                    HStack {
                        Image(systemName: "checkmark.seal.fill").frame(width: 75)
                            .foregroundColor(.accentColor)
                        Text("Faster Speech with Turbo")
                    }
                }
                .font(.title2)
                Spacer()
                
                if entitlementManager.hasPremium {
                    Text("Thank you for purchasing Premium!")
                    .font(.title)
                } else {
                    VStack(spacing:10) {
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
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Text(product.displayName).font(.title2).foregroundColor(.primary)
                                        Spacer()
                                        Text(product.displayPrice).font(.body).foregroundColor(.primary)
                                    }
                                    Divider()
                                    Text(product.description).font(.caption).foregroundColor(.secondary)
                                }
                                .padding()
                                .cornerRadius(20)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 20)
                                        .stroke(Color.accentColor, lineWidth: 3)
                                )
                            }
                        }
                    }
                    Spacer()
                    HStack{
                        Link(destination: URL(string: "https://millers.cloud/privacy-policy")!) {
                            Text("Privacy Policy").font(.body).foregroundColor(.primary)
                        }
                        Link(destination: URL(string: "https://millers.cloud/terms-of-service")!) {
                            Text("Terms of Service").font(.body).foregroundColor(.primary)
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
        }
    }
}
