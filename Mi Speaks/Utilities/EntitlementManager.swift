//
//  EntitlementManager.swift
//  Step10
//
//  Created by Josh Holtz on 9/19/22.
//

import SwiftUI

class EntitlementManager: ObservableObject {
    static let userDefaults = UserDefaults(suiteName: "group.com.blaineam.Mi-Speaks")!

    @AppStorage("hasPremium", store: userDefaults)
    var hasPremium: Bool = false
}
