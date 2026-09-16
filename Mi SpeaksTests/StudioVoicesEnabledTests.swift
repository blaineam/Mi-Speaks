//
//  StudioVoicesEnabledTests.swift
//  Mi SpeaksTests
//
//  Studio Voices shipped disabled in every Release build: the enable flag
//  defaulted OFF outside Debug and nothing in the app ever set it. Debug
//  defaulted it ON, so no development build could see the problem.
//

import XCTest
@testable import Mi_Speaks

final class StudioVoicesEnabledTests: XCTestCase {

    private let key = "MiSpeaks.studioVoicesEnabled"
    private var saved: Any?

    override func setUp() {
        super.setUp()
        saved = EntitlementManager.userDefaults.object(forKey: key)
    }

    override func tearDown() {
        if let saved {
            EntitlementManager.userDefaults.set(saved, forKey: key)
        } else {
            EntitlementManager.userDefaults.removeObject(forKey: key)
        }
        super.tearDown()
    }

    /// The shipping case: a fresh install, where nothing has written the key.
    func testEnabledByDefaultWhenNeverSet() {
        EntitlementManager.userDefaults.removeObject(forKey: key)
        XCTAssertTrue(
            StudioVoiceSettings.isEnabled,
            "a fresh install must have Studio Voices on — there is no switch to turn them on"
        )
    }

    /// The kill switch still works.
    func testCanBeTurnedOffExplicitly() {
        StudioVoiceSettings.isEnabled = false
        XCTAssertFalse(StudioVoiceSettings.isEnabled)
        StudioVoiceSettings.isEnabled = true
        XCTAssertTrue(StudioVoiceSettings.isEnabled)
    }

    /// Nothing about the default may depend on the build configuration: that
    /// difference is exactly what hid this from every development build.
    func testDefaultDoesNotBranchOnBuildConfiguration() throws {
        let source = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Mi Speaks/Utilities/StudioVoice.swift"),
            encoding: .utf8
        )
        let getter = try XCTUnwrap(
            source.range(of: "static var isEnabled: Bool {").map { source[$0.lowerBound...].prefix(400) }
        )
        XCTAssertFalse(getter.contains("#if DEBUG"), "the enable flag's default must not differ in Release")
    }
}
