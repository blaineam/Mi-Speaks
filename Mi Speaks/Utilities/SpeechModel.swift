//
//  SpeechModel.swift
//  Mi Speaks
//
//  Shared between the iOS app and the watchOS app.
//

import Foundation

struct Speech: Codable, Identifiable {
    var id = UUID()
    var length: Int = 0
    var playbackPosition: Int = 0
    var playbackPercentage: Int {
        guard length > 0 else {
            return 0
        }
        return Int(
            (
                Double(
                    self.playbackPosition
                )
                /
                Double(
                    length
                )
            )
            *
            100
        )
    }
}
