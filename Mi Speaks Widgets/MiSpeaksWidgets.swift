//
//  MiSpeaksWidgets.swift
//  Mi Speaks Widgets
//
//  "Resume Reading" widget: shows the last speech + progress and deep links
//  straight back into playback (mispeaks://speech/<id>?play=1).
//

import AppIntents
import SwiftUI
import WidgetKit

// ResumeReadingConfigIntent and the widget kind live in WidgetBridge.swift
// (shared with the app so it can donate Smart Stack relevance).

// MARK: - Timeline

struct ResumeReadingEntry: TimelineEntry {
    let date: Date
    let info: LastReadInfo?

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
    func placeholder(in context: Context) -> ResumeReadingEntry {
        return .placeholder
    }

    func snapshot(for configuration: ResumeReadingConfigIntent, in context: Context) async -> ResumeReadingEntry {
        if context.isPreview {
            return .placeholder
        }
        return ResumeReadingEntry(date: Date(), info: LastReadStore.load())
    }

    func timeline(for configuration: ResumeReadingConfigIntent, in context: Context) async -> Timeline<ResumeReadingEntry> {
        let entry = ResumeReadingEntry(date: Date(), info: LastReadStore.load())
        return Timeline(entries: [entry], policy: .never)
    }
}

// MARK: - Views

struct ResumeReadingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: ResumeReadingEntry

    var body: some View {
        Group {
            if let info = entry.info {
                content(info)
                    .widgetURL(deepLink(for: info))
            } else {
                emptyState
            }
        }
        .containerBackground(.background, for: .widget)
    }

    private func deepLink(for info: LastReadInfo) -> URL {
        return AppRouter.deepLinkURL(for: info.speechID, autoplay: true)
    }

    @ViewBuilder
    private func content(_ info: LastReadInfo) -> some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: Double(info.progressPercentage), in: 0...100) {
                Image(systemName: "waveform")
            } currentValueLabel: {
                Text("\(info.progressPercentage)%")
            }
            .gaugeStyle(.accessoryCircular)
        case .accessoryInline:
            Text("\(Image(systemName: "waveform")) \(info.title) · \(info.progressPercentage)%")
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: "play.circle.fill")
                    Text("Resume Reading")
                        .font(.headline)
                }
                Text(info.title)
                    .font(.caption)
                    .lineLimit(1)
                Gauge(value: Double(info.progressPercentage), in: 0...100) {
                    EmptyView()
                }
                .gaugeStyle(.accessoryLinearCapacity)
            }
        case .systemMedium:
            HStack(spacing: 12) {
                progressRing(info, size: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Resume Reading")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(info.title)
                        .font(.headline)
                        .lineLimit(2)
                    Text("\(info.progressPercentage)% read")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(.tint)
            }
        default: // systemSmall
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: "waveform")
                        .foregroundStyle(.tint)
                    Spacer()
                    Image(systemName: "play.circle.fill")
                        .foregroundStyle(.tint)
                }
                .font(.title3)
                Spacer()
                Text(info.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                Gauge(value: Double(info.progressPercentage), in: 0...100) {
                    EmptyView()
                }
                .gaugeStyle(.accessoryLinearCapacity)
                Text("\(info.progressPercentage)% read")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func progressRing(_ info: LastReadInfo, size: CGFloat) -> some View {
        Gauge(value: Double(info.progressPercentage), in: 0...100) {
            Image(systemName: "waveform")
        } currentValueLabel: {
            Text("\(info.progressPercentage)%")
                .font(.caption2)
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .frame(width: size, height: size)
    }

    @ViewBuilder
    private var emptyState: some View {
        switch family {
        case .accessoryInline:
            Text("\(Image(systemName: "waveform")) Nothing to resume")
        case .accessoryCircular:
            Image(systemName: "waveform")
                .font(.title2)
        default:
            VStack(spacing: 6) {
                Image(systemName: "waveform")
                    .font(.title2)
                    .foregroundStyle(.tint)
                Text("Nothing to resume yet")
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Widget

struct ResumeReadingWidget: Widget {
    static let kind = WidgetBridge.resumeWidgetKind

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: Self.kind,
            intent: ResumeReadingConfigIntent.self,
            provider: ResumeReadingProvider()
        ) { entry in
            ResumeReadingWidgetView(entry: entry)
        }
        .configurationDisplayName("Resume Reading")
        .description("Jump back into the speech you were listening to.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline,
        ])
    }
}

@main
struct MiSpeaksWidgetBundle: WidgetBundle {
    var body: some Widget {
        ResumeReadingWidget()
    }
}
