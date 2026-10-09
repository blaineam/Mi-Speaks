//
//  MiSpeaksWidgets.swift
//  Mi Speaks Widgets
//
//  "Resume Reading" widget: shows the last speech + progress and deep links
//  straight back into playback (mispeaks://speech/<id>?play=1).
//
//  While speech is actively playing, the medium and large families flip to a
//  read-along face — the sentence currently being spoken with the current
//  word highlighted in the app accent (the shared pink AccentColor asset),
//  like the main app's reader.
//
//  Word-highlight cadence constraint, stated honestly: WidgetKit has no
//  push rendering — every visual change is a timeline reload. The app
//  pushes word ticks throttled to ~2.5/s (ContentView) and those reloads
//  are budget-exempt only while the app is foreground (true for on-screen
//  TTS). So the highlight tracks the spoken word closely in the foreground
//  but is not guaranteed per-word at full speech rate; backgrounded
//  playback degrades to the budgeted cadence (effectively sentence-level).
//

import AppIntents
import SwiftUI
import WidgetKit
#if EXTENSIONS_UNDER_TEST
// The unit-test target compiles this file to render each family and state;
// there, the entry and last-read types live in the app module.
@testable import Mi_Speaks
#endif

/// The app's brand pink, read straight from the SHARED `AccentColor` asset
/// (the same asset the main-app reader highlights with — see
/// ContentView's `.accent.opacity(...)`). Loaded BY NAME so it is immune to
/// the WidgetKit accent-environment override / `.tint` leakage that made the
/// read-along highlight render system-blue. Never a hardcoded color.
private let appAccent = Color("AccentColor")

// ResumeReadingConfigIntent, ResumeReadingEntry, ResumeReadingProvider, and
// the widget kind live in WidgetBridge.swift (shared with the app so it can
// donate Smart Stack relevance and so the timeline provider is unit-testable).

// MARK: - Views

struct ResumeReadingWidgetView: View {
    @Environment(\.widgetFamily) private var environmentFamily
    var entry: ResumeReadingEntry
    /// Set only by tests: `widgetFamily` is read-only outside WidgetKit.
    var familyOverride: WidgetFamily? = nil

    private var family: WidgetFamily { familyOverride ?? environmentFamily }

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
                    .foregroundStyle(appAccent)
                Spacer()
                Image(systemName: "play.circle.fill")
                    .foregroundStyle(appAccent)
            }
            .font(.title3)
            Spacer(minLength: 2)
            Text(info.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .foregroundStyle(.primary)
            Gauge(value: Double(info.progressPercentage), in: 0...100) {
                EmptyView()
            }
            .gaugeStyle(.accessoryLinearCapacity)
            .tint(appAccent)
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
                .foregroundStyle(appAccent)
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
                    .foregroundStyle(appAccent)
                Spacer()
            }
        }
    }

    // MARK: Read-along face (playing)

    /// Mirrors the main app's reader: the sentence being spoken with the
    /// current word highlighted in the app accent (same pink as the reader),
    /// set against an accent highlight bar, with the speech title + progress
    /// beneath. The highlight advances on the word ticks the app pushes
    /// (throttled to ~2.5/s); see the header comment for the WidgetKit
    /// cadence constraint.
    private func readAlong(_ info: LastReadInfo, sentence: String, sentenceFont: Font, sentenceLines: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "waveform")
                    .symbolEffect(.variableColor.iterative, options: .repeating)
                    .foregroundStyle(appAccent)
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
                    .fill(appAccent)
                    .frame(width: 3)
                    .widgetAccentable()
                Text(readAlongText(sentence, wordRange: info.currentWordRange))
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
                .tint(appAccent)
                Text(info.title)
                    .font(.caption)
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// The read-along sentence with the word being spoken highlighted in the
    /// app accent color (the same shared AccentColor asset the main app's
    /// reader uses — never a hardcoded color). Range is UTF-16, validated by
    /// LastReadInfo.currentWordRange; no range → plain sentence.
    private func readAlongText(_ sentence: String, wordRange: NSRange?) -> AttributedString {
        var attributed = AttributedString(sentence)
        guard let wordRange,
              let range = Range(wordRange, in: attributed) else { return attributed }
        // Filled brand-pink background behind the spoken word — same treatment
        // as the main app's reader and the watch app (AttributedString
        // backgroundColor renders as a tight rounded highlight in Text). Drawn
        // strong so it reads clearly as a pink highlight at widget scale.
        attributed[range].backgroundColor = appAccent
        attributed[range].foregroundColor = .white
        return attributed
    }

    // MARK: Shared pieces

    private func header(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "waveform")
                .foregroundStyle(appAccent)
            Text(text)
                .font(.caption.weight(.semibold))
                .textCase(.uppercase)
                .foregroundStyle(.secondary)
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
        .tint(appAccent)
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
                .foregroundStyle(appAccent)
        default:
            VStack(spacing: 6) {
                Image(systemName: "waveform")
                    .font(.title2)
                    .foregroundStyle(appAccent)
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

#if !EXTENSIONS_UNDER_TEST
@main
struct MiSpeaksWidgetBundle: WidgetBundle {
    var body: some Widget {
        ResumeReadingWidget()
    }
}
#endif
