//
//  ResumeReadingWidgetViewTests.swift
//  Mi SpeaksTests
//
//  The Resume Reading widget's faces, rendered off screen for every family
//  and state. WidgetKit's own gallery and configuration UI belong to the Home
//  Screen and can't be reached from XCUITest; this is where the widget's
//  views run. MiSpeaksWidgets.swift is compiled into this target (its
//  `@main` bundle is left out here).
//

import SwiftUI
import WidgetKit
import XCTest
@testable import Mi_Speaks

@MainActor
final class ResumeReadingWidgetViewTests: XCTestCase {

    private static let id = UUID(uuidString: "33333333-0000-0000-0000-000000000001")!

    private static let resume = LastReadInfo(
        speechID: id, title: "The Lantern Coast", progressPercentage: 42, updatedAt: Date()
    )

    private static let readingAlong = LastReadInfo(
        speechID: id, title: "The Lantern Coast", progressPercentage: 43, updatedAt: Date(),
        isPlaying: true, currentSentence: "At the end of the point stood the lighthouse.",
        currentWordRange: NSRange(location: 33, length: 10)
    )

    private static let sizes: [WidgetFamily: CGSize] = [
        .systemSmall: CGSize(width: 170, height: 170),
        .systemMedium: CGSize(width: 364, height: 170),
        .systemLarge: CGSize(width: 364, height: 382),
        .accessoryCircular: CGSize(width: 76, height: 76),
        .accessoryRectangular: CGSize(width: 172, height: 76),
        .accessoryInline: CGSize(width: 257, height: 26),
    ]

    private func render(_ info: LastReadInfo?, as family: WidgetFamily) throws -> UIImage {
        let size = try XCTUnwrap(Self.sizes[family])
        let view = ResumeReadingWidgetView(
            entry: ResumeReadingEntry(date: Date(), info: info), familyOverride: family
        )
        .frame(width: size.width, height: size.height)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.uiImage, "\(family) did not render")
        XCTAssertEqual(image.size.width, size.width, accuracy: 1)
        XCTAssertEqual(image.size.height, size.height, accuracy: 1)
        return image
    }

    func testEveryFamilyRendersTheResumeFace() throws {
        for family in Self.sizes.keys {
            _ = try render(Self.resume, as: family)
        }
    }

    func testEveryFamilyRendersTheReadAlongFace() throws {
        for family in Self.sizes.keys {
            _ = try render(Self.readingAlong, as: family)
        }
    }

    func testEveryFamilyRendersTheEmptyState() throws {
        for family in Self.sizes.keys {
            _ = try render(nil, as: family)
        }
    }

    func testReadAlongWithAnOutOfRangeWordStillRenders() throws {
        // A stale word range (the sentence changed under it) must not trap.
        let stale = LastReadInfo(
            speechID: Self.id, title: "T", progressPercentage: 10, updatedAt: Date(),
            isPlaying: true, currentSentence: "Short.", currentWordRange: NSRange(location: 3, length: 40)
        )
        XCTAssertNil(stale.currentWordRange, "an impossible range is dropped")
        _ = try render(stale, as: .systemMedium)
        _ = try render(stale, as: .systemLarge)
    }

    func testFinishedAndUntouchedProgressRender() throws {
        for percent in [0, 100] {
            let info = LastReadInfo(speechID: Self.id, title: "Done", progressPercentage: percent, updatedAt: Date())
            for family in Self.sizes.keys { _ = try render(info, as: family) }
        }
    }

    func testTheWidgetDeepLinksBackIntoPlayback() throws {
        let entry = ResumeReadingEntry(date: Date(), info: Self.resume)
        let url = try XCTUnwrap(entry.deepLink)
        XCTAssertEqual(url.scheme, "mispeaks")
        XCTAssertTrue(url.absoluteString.contains(Self.id.uuidString))
        XCTAssertTrue(url.absoluteString.contains("play=1"))
        XCTAssertNil(ResumeReadingEntry(date: Date(), info: nil).deepLink)
    }

    func testTheWidgetConfigurationIsTheResumeReadingKind() {
        XCTAssertEqual(ResumeReadingWidget.kind, WidgetBridge.resumeWidgetKind)
        _ = ResumeReadingWidget().body
    }
}
