//
//  StudioVoiceStub.swift
//  Mi Speaks
//
//  A stand-in for the Studio Voices engine in the iOS Simulator.
//
//  MLX cannot create a Metal device in the simulator: it calls `abort()`
//  inside `mlx::core::metal::Device::Device()`, so merely TOUCHING an MLX API
//  there kills the process. `KokoroSpeechEngine.isSupported` is false in the
//  simulator for that reason, and because every Studio surface is gated on it,
//  the whole 2.0 feature set was unreachable without a physical device — no
//  picker section, no preview, no prepare row, no clip playback, and so no
//  App Store screenshots of the thing the release is about.
//
//  This substitutes `AVSpeechSynthesizer` for the neural renderer and keeps
//  everything AROUND it real: the render-ahead buffer, the clip player, the
//  prepared-audio store, the foreground gate and the word timings are the
//  shipping code paths, driven exactly as they are on a device. Only the
//  samples differ — which is the one thing a screenshot cannot show anyway.
//
//  It cannot reach hardware. `isActive` is inside
//  `#if targetEnvironment(simulator)`, so on any build that can be installed
//  on a device — every TestFlight and App Store build included — it is a
//  compile-time false and the real engine is the only engine. It also stands
//  down under XCTest, where the suite asserts the genuine availability rules
//  and a stub answering "installed" would quietly make them vacuous.
//

import AVFoundation
import Foundation

enum StudioVoiceStub {

    /// Whether the simulator stand-in is in play.
    static var isActive: Bool {
        #if targetEnvironment(simulator)
        #if DEBUG
        // UI tests choose: the stand-in on (Studio surfaces) or off (system
        // voices, and the model reads as not installed).
        if UITestMode.isActive { return UITestMode.usesStudioStub }
        #endif
        return !isRunningTests
        #else
        return false
        #endif
    }

    /// What the stub reports as installed, so the storage screen has a
    /// plausible row instead of a zero. Matches the real footprint: 310 MB of
    /// weights plus 28 voice packs.
    static let installedBytes: Int64 = 325_000_000

    /// The unit suite runs in the simulator too, and it asserts that Studio
    /// Voices are unavailable there. Injecting into the host process is what
    /// puts XCTest's classes in it.
    private static var isRunningTests: Bool {
        NSClassFromString("XCTestCase") != nil
    }
}

/// Carries a `SpeechEngine` across a concurrency boundary.
///
/// `SpeechEngine` is deliberately NOT `Sendable`: the claim would be forced
/// onto all eight conformers, and `SystemSpeechEngine` leaves `cancelled`
/// unguarded. The engines actually handed to render queues — Kokoro and the
/// simulator stub — serialise their renders behind their own locks, so the
/// assertion is narrow and true at each site that uses this.
struct EngineBox: @unchecked Sendable {
    let engine: SpeechEngine
    init(_ engine: SpeechEngine) { self.engine = engine }
}

/// The engine Mi Speaks should use for Studio voices in this process.
enum StudioEngine {

    /// Whether Studio Voices can run here at all — the real MLX engine on a
    /// device, or the simulator stand-in. This, not
    /// `KokoroSpeechEngine.isSupported`, is what UI should ask: `isSupported`
    /// answers the narrower question of whether MLX may be touched, and is
    /// what keeps the MLX call sites safe.
    static var isAvailable: Bool {
        KokoroSpeechEngine.isSupported || StudioVoiceStub.isActive
    }

    /// The ONE Studio engine in the process.
    ///
    /// It used to be one per caller — the reader, Prepare for Offline and the
    /// voice previewer each made their own — and each one loads 310 MB of
    /// weights and peaks around 1.4 GB while rendering. Three copies resident,
    /// two renders in flight, and iOS jetsams the app; that is what crashed
    /// during Prepare for Offline. One engine, and `KokoroSpeechEngine`
    /// serialises renders internally.
    nonisolated(unsafe) static let shared: SpeechEngine = make()

    /// A fresh engine. Only for tests and the DEBUG lab, which want to load and
    /// unload independently of the running app; everything shipping uses
    /// `shared`.
    static func make() -> SpeechEngine {
        StudioVoiceStub.isActive ? StubStudioEngine() : KokoroSpeechEngine()
    }
}

/// `AVSpeechSynthesizer` wearing the neural engine's constraints.
///
/// Deliberately keeps `requiresPrerendering` and the foreground gate even
/// though a system synthesizer needs neither: the point of running in the
/// simulator is to exercise the render-ahead and prepared-audio behaviour,
/// and an engine that could render from the background would exercise a
/// different app.
final class StubStudioEngine: SpeechEngine {

    let identifier = "studio-stub"
    let requiresPrerendering = true

    private let foreground: ForegroundState
    private let system: SystemSpeechEngine

    init(foreground: ForegroundState = .shared) {
        self.foreground = foreground
        self.system = SystemSpeechEngine(
            resolveVoice: { StubStudioEngine.systemVoice(forStudio: $0) }
        )
    }

    var canRenderNow: Bool { foreground.isActive }

    func render(
        sentence: String,
        voice: String,
        rate: Float,
        to url: URL
    ) throws -> RenderedClip {
        guard foreground.isActive else { throw SpeechEngineError.notPermittedRightNow }
        // Rate is ignored here for the same reason Kokoro ignores it: clips are
        // always rendered at natural speed and the player changes speed during
        // playback, so a speed change never invalidates a buffer.
        return try system.render(sentence: sentence, voice: voice, rate: 1, to: url)
    }

    func cancelRendering() {
        system.cancelRendering()
    }

    @discardableResult
    func warmUp() throws -> TimeInterval {
        let started = Date()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("studio-stub-warmup.caf")
        _ = try? render(sentence: "Ready.", voice: StudioVoice.default, rate: 1, to: url)
        try? FileManager.default.removeItem(at: url)
        return Date().timeIntervalSince(started)
    }

    /// A distinct system voice per Studio voice, matched on accent and gender,
    /// so previews differ from one another the way the real ones do rather
    /// than 28 rows all sounding identical.
    static func systemVoice(forStudio id: String) -> AVSpeechSynthesisVoice? {
        guard let studio = StudioVoice.components(of: id).first else { return nil }
        let sameLanguage = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language == studio.accent.languageCode }
            .sorted { $0.identifier < $1.identifier }
        let sameGender = sameLanguage.filter {
            $0.gender == (studio.isFemale ? .female : .male)
        }
        let pool = sameGender.isEmpty ? sameLanguage : sameGender
        guard !pool.isEmpty else { return nil }
        // A stable hash, not `hashValue`: Swift seeds that per process, which
        // would move every voice's sound between launches.
        return pool[Int(stableHash(studio.id) % UInt64(pool.count))]
    }

    private static func stableHash(_ text: String) -> UInt64 {
        var hash: UInt64 = 5381
        for byte in text.utf8 {
            hash = (hash &* 33) &+ UInt64(byte)
        }
        return hash
    }
}
