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

// MARK: - Resume Reading timeline (shared so it's unit-testable)

struct ResumeReadingEntry: TimelineEntry {
    let date: Date
    let info: LastReadInfo?

    /// Deep link straight back into playback of the last-read speech
    /// (mispeaks://speech/<id>?play=1); nil when there is nothing to resume.
    var deepLink: URL? {
        guard let info else { return nil }
        return AppRouter.deepLinkURL(for: info.speechID, autoplay: true)
    }

    static let placeholder = ResumeReadingEntry(
        date: Date(),
        info: LastReadInfo(
            speechID: UUID(),
            title: "The Adventures of Sherlock Holmes",
            progressPercentage: 42,
            updatedAt: Date()
        )
    )
}

struct ResumeReadingProvider: AppIntentTimelineProvider {
    /// Injectable store read (tests use an isolated UserDefaults suite); the
    /// widget reads the real app-group LastReadStore.
    var loadInfo: () -> LastReadInfo? = { LastReadStore.load() }

    /// The single entry every timeline/snapshot carries: the last-read
    /// speech's title + progress %, with the deep link derived on the entry.
    func currentEntry(date: Date = Date()) -> ResumeReadingEntry {
        return ResumeReadingEntry(date: date, info: loadInfo())
    }

    func placeholder(in context: Context) -> ResumeReadingEntry {
        return .placeholder
    }

    func snapshot(for configuration: ResumeReadingConfigIntent, in context: Context) async -> ResumeReadingEntry {
        if context.isPreview {
            return .placeholder
        }
        return currentEntry()
    }

    func timeline(for configuration: ResumeReadingConfigIntent, in context: Context) async -> Timeline<ResumeReadingEntry> {
        // .never: the app reloads timelines explicitly whenever progress
        // changes (WidgetBridge.updateLastRead), so no polling schedule.
        return Timeline(entries: [currentEntry()], policy: .never)
    }
}

enum WidgetBridge {
    static let resumeWidgetKind = "ResumeReadingWidget"

    /// How long a partially-read speech stays "relevant" to the Smart Stack
    /// after the user listens.
    static let relevanceWindow: TimeInterval = 4 * 60 * 60

    /// Record the most recently read speech and refresh widget surfaces.
    ///
    /// `isPlaying` + `currentSentence` + `currentWordRange` feed the
    /// widget's read-along face (medium/large families show the sentence
    /// being spoken with the current word highlighted). Reloads are
    /// throttled by the visible-change guard below plus the caller-side
    /// word throttle in ContentView, so while speaking the timeline
    /// refreshes on word ticks / sentence boundaries / whole-percent
    /// changes — and those reloads don't count against the WidgetKit
    /// budget while the app is foreground (true during on-screen TTS
    /// playback; backgrounded playback degrades to the budgeted cadence,
    /// i.e. effectively sentence-granular).
    ///
    /// Returns true when the snapshot actually changed (and was therefore
    /// persisted + the widget reloaded); false when the visible-change guard
    /// short-circuited. `store` is injectable so the guard is unit-testable
    /// against an isolated UserDefaults suite — production passes nil and the
    /// real app-group store is used.
    @discardableResult
    static func updateLastRead(
        speechID: UUID,
        title: String,
        progressPercentage: Int,
        isPlaying: Bool = false,
        currentSentence: String? = nil,
        currentWordRange: NSRange? = nil,
        store: UserDefaults? = nil
    ) -> Bool {
        let info = LastReadInfo(
            speechID: speechID,
            title: title,
            progressPercentage: progressPercentage,
            updatedAt: Date(),
            isPlaying: isPlaying,
            currentSentence: isPlaying ? currentSentence : nil,
            currentWordRange: isPlaying ? currentWordRange : nil
        )
        // Avoid churn: only push when something visible changed.
        if let existing = LastReadStore.load(from: store),
           existing.speechID == info.speechID,
           existing.title == info.title,
           existing.progressPercentage == info.progressPercentage,
           (existing.isPlaying ?? false) == isPlaying,
           existing.currentSentence == info.currentSentence,
           existing.currentWordLocation == info.currentWordLocation,
           existing.currentWordLength == info.currentWordLength {
            return false
        }
        LastReadStore.save(info, to: store)
        WidgetCenter.shared.reloadTimelines(ofKind: resumeWidgetKind)
        donateRelevance(progressPercentage: progressPercentage)
        return true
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
