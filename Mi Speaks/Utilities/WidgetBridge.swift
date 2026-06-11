//
//  WidgetBridge.swift
//  Mi Speaks
//
//  Shared between the app and the widget extension: the widget's
//  configuration intent type, its kind string, and the app-side update path
//  (last-read snapshot + timeline reload + Smart Stack relevance donation).
//

import AppIntents
import Foundation
import WidgetKit

/// Configuration intent for the Resume Reading widget. Lives in this shared
/// file so the app can donate RelevantIntents for it.
struct ResumeReadingConfigIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Resume Reading"
    static let description = IntentDescription("Shows your most recent speech and reading progress.")
}

enum WidgetBridge {
    static let resumeWidgetKind = "ResumeReadingWidget"

    /// How long a partially-read speech stays "relevant" to the Smart Stack
    /// after the user listens.
    static let relevanceWindow: TimeInterval = 4 * 60 * 60

    /// Record the most recently read speech and refresh widget surfaces.
    static func updateLastRead(speechID: UUID, title: String, progressPercentage: Int) {
        let info = LastReadInfo(
            speechID: speechID,
            title: title,
            progressPercentage: progressPercentage,
            updatedAt: Date()
        )
        // Avoid churn: only push when something visible changed.
        if let existing = LastReadStore.load(),
           existing.speechID == info.speechID,
           existing.title == info.title,
           existing.progressPercentage == info.progressPercentage {
            return
        }
        LastReadStore.save(info)
        WidgetCenter.shared.reloadTimelines(ofKind: resumeWidgetKind)
        donateRelevance(progressPercentage: progressPercentage)
    }

    /// Donate RelevantContext so the widget surfaces in the Smart Stack
    /// while a speech is partially read (1–99%).
    static func donateRelevance(progressPercentage: Int) {
        Task {
            do {
                if (1...99).contains(progressPercentage) {
                    let interval = DateInterval(start: Date(), duration: relevanceWindow)
                    let relevant = RelevantIntent(
                        ResumeReadingConfigIntent(),
                        widgetKind: resumeWidgetKind,
                        relevance: .date(interval: interval, kind: .default)
                    )
                    try await RelevantIntentManager.shared.updateRelevantIntents([relevant])
                } else {
                    try await RelevantIntentManager.shared.updateRelevantIntents([RelevantIntent]())
                }
            } catch {
                Swift.print("Relevance donation failed: \(error)")
            }
        }
    }
}
