//
//  MiSpeaksWidgets.swift
//  Mi Speaks Widgets
//
//  "Resume Reading" widget: shows the last speech + progress and deep links
//  straight back into playback (mispeaks://speech/<id>?play=1).
//
//  While speech is actively playing, the medium and large families flip to a
//  read-along face — the sentence currently being spoken, like the main
//  app's reader. Timeline widgets can't update per word (WidgetKit has no
//  sub-second refresh), so read-along is sentence-granular: the app reloads
//  the timeline on sentence boundaries via WidgetBridge.updateLastRead
//  (budget-exempt while the app is foreground / holds the active TTS audio
//  session).
//

import AppIntents
import SwiftUI
import WidgetKit

// ResumeReadingConfigIntent, ResumeReadingEntry, ResumeReadingProvider, and
// the widget kind live in WidgetBridge.swift (shared with the app so it can
// donate Smart Stack relevance and so the timeline provider is unit-testable).

// MARK: - Views

struct ResumeReadingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: ResumeReadingEntry

    var body: some View {
        Group {
            if let info = entry.info {
                content(info)
                    .widgetURL(entry.deepLink)
            } else {
                emptyState
            }
        }
        .containerBackground(.background, for: .widget)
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
            .widgetAccentable()
        case .accessoryInline:
            Text("\(Image(systemName: "waveform")) \(info.title) · \(info.progressPercentage)%")
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: info.isReadingAlong ? "waveform" : "play.circle.fill")
                    Text(info.isReadingAlong ? "Now Reading" : "Resume Reading")
                        .font(.headline)
                }
                .widgetAccentable()
                Text(info.title)
                    .font(.caption)
                    .lineLimit(1)
                Gauge(value: Double(info.progressPercentage), in: 0...100) {
                    EmptyView()
                }
                .gaugeStyle(.accessoryLinearCapacity)
            }
        case .systemMedium:
            if info.isReadingAlong, let sentence = info.currentSentence {
                readAlong(info, sentence: sentence, sentenceFont: .subheadline.weight(.medium), sentenceLines: 3)
            } else {
                resumeMedium(info)
            }
        case .systemLarge:
            if info.isReadingAlong, let sentence = info.currentSentence {
                readAlong(info, sentence: sentence, sentenceFont: .title3.weight(.medium), sentenceLines: 7)
            } else {
                resumeLarge(info)
            }
        default: // systemSmall
            resumeSmall(info)
        }
    }

    // MARK: Resume faces (idle / paused)

    private func resumeSmall(_ info: LastReadInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "waveform")
                    .foregroundStyle(.tint)
                Spacer()
                Image(systemName: "play.circle.fill")
                    .foregroundStyle(.tint)
            }
            .font(.title3)
            .widgetAccentable()
            Spacer(minLength: 2)
            Text(info.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .foregroundStyle(.primary)
            Gauge(value: Double(info.progressPercentage), in: 0...100) {
                EmptyView()
            }
            .gaugeStyle(.accessoryLinearCapacity)
            .tint(.accentColor)
            Text("\(info.progressPercentage)% read")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func resumeMedium(_ info: LastReadInfo) -> some View {
        HStack(spacing: 14) {
            progressRing(info, size: 64)
            VStack(alignment: .leading, spacing: 4) {
                header("Resume Reading")
                Text(info.title)
                    .font(.headline)
                    .lineLimit(2)
                    .foregroundStyle(.primary)
                Text("\(info.progressPercentage)% read")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "play.circle.fill")
                .font(.system(size: 36))
                .foregroundStyle(.tint)
                .widgetAccentable()
        }
    }

    private func resumeLarge(_ info: LastReadInfo) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header("Resume Reading")
            Spacer(minLength: 0)
            HStack(spacing: 16) {
                progressRing(info, size: 84)
                VStack(alignment: .leading, spacing: 6) {
                    Text(info.title)
                        .font(.title3.weight(.semibold))
                        .lineLimit(3)
                        .foregroundStyle(.primary)
                    Text("\(info.progressPercentage)% read")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Label("Tap to keep listening", systemImage: "play.circle.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.tint)
                    .widgetAccentable()
                Spacer()
            }
        }
    }

    // MARK: Read-along face (playing)

    /// Mirrors the main app's reader: the sentence being spoken, set against
    /// an accent highlight bar, with the speech title + progress beneath.
    /// Sentence-granular by design — see the header comment for why word-level
    /// sync isn't possible in a timeline widget.
    private func readAlong(_ info: LastReadInfo, sentence: String, sentenceFont: Font, sentenceLines: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "waveform")
                    .symbolEffect(.variableColor.iterative, options: .repeating)
                    .foregroundStyle(.tint)
                Text("Now Reading")
                    .font(.caption.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(info.progressPercentage)%")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .widgetAccentable()
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(.tint)
                    .frame(width: 3)
                    .widgetAccentable()
                Text(sentence)
                    .font(sentenceFont)
                    .lineLimit(sentenceLines)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 4) {
                Gauge(value: Double(info.progressPercentage), in: 0...100) {
                    EmptyView()
                }
                .gaugeStyle(.accessoryLinearCapacity)
                .tint(.accentColor)
                Text(info.title)
                    .font(.caption)
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Shared pieces

    private func header(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "waveform")
                .foregroundStyle(.tint)
            Text(text)
                .font(.caption.weight(.semibold))
                .textCase(.uppercase)
                .foregroundStyle(.secondary)
        }
        .widgetAccentable()
    }

    private func progressRing(_ info: LastReadInfo, size: CGFloat) -> some View {
        Gauge(value: Double(info.progressPercentage), in: 0...100) {
            Image(systemName: "waveform")
        } currentValueLabel: {
            Text("\(info.progressPercentage)%")
                .font(.caption2)
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .tint(.accentColor)
        .frame(width: size, height: size)
        .widgetAccentable()
    }

    @ViewBuilder
    private var emptyState: some View {
        switch family {
        case .accessoryInline:
            Text("\(Image(systemName: "waveform")) Nothing to resume")
        case .accessoryCircular:
            Image(systemName: "waveform")
                .font(.title2)
                .widgetAccentable()
        default:
            VStack(spacing: 6) {
                Image(systemName: "waveform")
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .widgetAccentable()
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
        .description("Jump back into the speech you were listening to — and read along while it plays.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .systemLarge,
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
