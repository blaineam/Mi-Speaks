//
//  AriNarrationBridge.swift
//  Mi Speaks
//
//  Lending Studio Voices to Ari.
//
//  Ari narrates generated films, and until now it did so with
//  `AVSpeechSynthesizer` — which is instantly recognisable as a computer
//  reading aloud, over footage somebody spent real money generating. Mi Speaks
//  already has the neural engine, the voices, the G2P supplement and the
//  render-ahead machinery; none of that should have to be built a second time
//  in another app, and a subscriber should not have to hear the system voice
//  just because the words are somewhere else.
//
//  So Ari asks. It leaves a job in the shared App Group container and opens
//  `mispeaks://render?job=<id>`; this reads it, renders it with whatever engine
//  the entitlement allows, and writes the audio back beside the request. Ari
//  never sees a weight, a voice file or a lexicon — only a finished clip.
//
//  The premium gate is the same one the export intent uses, checked here rather
//  than trusted from Ari: an app asking politely for a paid feature is still an
//  app asking, and the answer has to come from this side.
//

import AVFoundation
import Foundation
import UIKit

enum AriNarrationBridge {

    static let appGroup = "group.com.blaineam.Mi-Speaks"

    /// Test seam: unit tests point the bridge at a temporary folder instead of
    /// the real App Group container. Always nil in the app.
    nonisolated(unsafe) static var containerOverride: URL?

    /// Test seam: the system-voice renderer, so tests can supply a mocked
    /// synthesizer. The app always uses the default.
    nonisolated(unsafe) static var makeSystemRenderer: () -> TTSRenderer = { TTSRenderer() }

    private static var container: URL? {
        containerOverride ?? FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup)
    }

    /// Where Ari leaves requests and finds answers.
    private static var inbox: URL? {
        container?.appendingPathComponent("Ari/jobs", isDirectory: true)
    }

    private static var output: URL? {
        container?.appendingPathComponent("Ari/out", isDirectory: true)
    }

    /// The request, and the same file with the answer written into it.
    struct Job: Codable {
        var id: String
        var text: String
        var voiceID: String?
        var rate: Double
        var resultFilename: String?
        var failure: String?
    }

    // MARK: Routing

    /// True when this URL was ours. `mispeaks://render?job=<id>`.
    @discardableResult
    static func handle(url: URL) -> Bool {
        guard url.scheme?.lowercased() == AppRouter.scheme,
              url.host?.lowercased() == "render" else { return false }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        guard let id = components?.queryItems?.first(where: { $0.name == "job" })?.value,
              isValidJobID(id) else {
            return false
        }
        Task { await run(jobID: id) }
        return true
    }

    // MARK: Doing the work

    /// A job id is spliced into file names inside the shared container, so it
    /// must be a plain name: no separators, no `..`. Ari sends a UUID and
    /// Scripture Alone a prefixed one; anything else is refused rather than
    /// allowed to read or write outside `Ari/jobs` and `Ari/out`.
    static func isValidJobID(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 128 else { return false }
        return id.unicodeScalars.allSatisfy { scalar in
            switch scalar {
            case "a"..."z", "A"..."Z", "0"..."9", "-", "_": return true
            default: return false
            }
        }
    }

    /// Ceilings on one request. A six-shot film's narration is a few hundred
    /// characters; these leave room for a long chapter and nothing more.
    static let maxJobFileBytes = 2 * 1024 * 1024
    static let maxJobTextCharacters = 200_000

    static func run(jobID: String) async {
        guard isValidJobID(jobID) else { return }
        guard let inbox, let output else { return }

        // Republished on every request, not only at launch. The list is built
        // from what is installed on disk, and a voice downloaded after launch —
        // which is the normal case on a fresh install, where the weights arrive
        // a minute in — would otherwise stay invisible to Ari until the next
        // cold start. Observed exactly that: launch at 13:05 wrote an empty
        // list, the voices landed at 13:06, and Ari saw none of them.
        publishVoices()
        let request = inbox.appendingPathComponent("\(jobID).json")
        // The job file is written by another process: bound what is read and
        // what is rendered so a hostile or runaway request cannot exhaust
        // memory or keep the neural engine busy for hours.
        let size = (try? request.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= maxJobFileBytes,
              let data = try? Data(contentsOf: request),
              var job = try? JSONDecoder().decode(Job.self, from: data) else { return }
        // The id inside the file is attacker-controllable by anything in the App
        // Group; the validated URL id is the only one used in file names.
        job.id = jobID

        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let destination = output.appendingPathComponent("\(jobID).caf")

        do {
            guard job.text.count <= maxJobTextCharacters else { throw Failure.tooLong }
            try await render(job, to: destination)
            job.resultFilename = "Ari/out/\(jobID).caf"
        } catch {
            job.failure = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }

        // The answer is written beside the request under a name Ari watches for.
        let answer = inbox.appendingPathComponent("\(jobID).done.json")
        try? JSONEncoder().encode(job).write(to: answer, options: .atomic)
    }

    private static func render(_ job: Job, to destination: URL) async throws {
        let hasPremium = EntitlementManager.userDefaults.bool(forKey: "hasPremium")
        guard hasPremium else {
            throw Failure.premiumRequired
        }

        let voice = job.voiceID ?? defaultStudioVoice()
        let rate = Float(min(2.0, max(0.5, job.rate * 2)))

        guard StudioVoiceSettings.canUse(voice: voice, hasPremium: hasPremium) else {
            // A subscriber whose voice is not downloaded yet gets the system
            // renderer rather than an error: Ari's fallback would be the same
            // voice, and doing it here saves an app switch to be told no.
            try await renderWithSystemVoice(job.text, rate: rate, to: destination)
            return
        }

        // Metal work is refused unless the app says it is foreground. Opening a
        // URL brings Mi Speaks forward on iOS, but Ari opens it WITHOUT
        // activating on the Mac so a six-shot film is not six app switches —
        // and there the restriction does not apply. Asserted the same way
        // WebsiteSampleRenderer does for its own headless render.
        await MainActor.run { ForegroundState.shared.set(active: true) }

        let box = EngineBox(StudioEngine.make())
        let sentences = SentenceParser.parse(job.text).map(\.text)
        let pieces = sentences.isEmpty ? [job.text] : sentences

        var clips: [URL] = []
        defer { for clip in clips { try? FileManager.default.removeItem(at: clip) } }

        for (index, sentence) in pieces.enumerated() {
            let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let clipURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("ari-narration-\(job.id)-\(index).caf")
            _ = try await Task.detached(priority: .userInitiated) {
                try box.engine.render(sentence: trimmed, voice: voice, rate: rate, to: clipURL)
            }.value
            clips.append(clipURL)
        }
        guard !clips.isEmpty else { throw Failure.nothingToSay }

        if clips.count == 1 {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.copyItem(at: clips[0], to: destination)
        } else {
            try await join(clips, into: destination)
        }
    }

    /// The system synthesiser, for a request that is entitled but cannot reach
    /// a Studio voice.
    private static func renderWithSystemVoice(
        _ text: String, rate: Float, to destination: URL
    ) async throws {
        let renderer = makeSystemRenderer()
        let voice = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("en") }
            .max { $0.quality.rawValue < $1.quality.rawValue }
        try await Task.detached(priority: .userInitiated) {
            try renderer.render(text: text, voice: voice, rate: rate, to: destination)
        }.value
    }

    /// Joins the sentence clips into one file, in order.
    private static func join(_ clips: [URL], into destination: URL) async throws {
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(
            withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { throw Failure.couldNotJoin }

        var cursor = CMTime.zero
        for clip in clips {
            let asset = AVURLAsset(url: clip)
            guard let source = try await asset.loadTracks(withMediaType: .audio).first else { continue }
            let duration = try await asset.load(.duration)
            try track.insertTimeRange(
                CMTimeRange(start: .zero, duration: duration), of: source, at: cursor
            )
            cursor = CMTimeAdd(cursor, duration)
        }

        try? FileManager.default.removeItem(at: destination)
        guard let export = AVAssetExportSession(
            asset: composition, presetName: AVAssetExportPresetAppleM4A
        ) else { throw Failure.couldNotJoin }
        try await export.export(to: destination, as: .m4a)
    }

    private static func defaultStudioVoice() -> String {
        EntitlementManager.userDefaults.string(forKey: "MiSpeaks.selectedStudioVoice")
            ?? StudioVoice.all.first?.id
            ?? "af_heart"
    }

    // MARK: Telling Ari what is available

    /// Publishes the installed Studio voices so Ari can offer them by name.
    ///
    /// Written on launch and again before answering any request, because Ari
    /// has no way to query this app and a list it cannot see is a list it will
    /// not offer.
    static func publishVoices() {
        guard let container else { return }
        let directory = container.appendingPathComponent("Ari", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        struct Published: Codable {
            let id: String
            let name: String
            let language: String?
        }
        let installed = StudioVoice.all
            .filter { StudioVoiceStore.isVoiceInstalled($0.id) }
            .map { Published(id: $0.id, name: $0.displayName, language: $0.accent.languageCode) }

        let url = directory.appendingPathComponent("voices.json")
        guard let data = try? JSONEncoder().encode(installed) else { return }
        try? data.write(to: url, options: .atomic)
    }

    enum Failure: LocalizedError {
        case premiumRequired
        case nothingToSay
        case couldNotJoin
        case tooLong

        var errorDescription: String? {
            switch self {
            case .premiumRequired:
                return String(localized: "Studio Voices need a Mi Speaks subscription.")
            case .nothingToSay:
                return String(localized: "There was nothing to read.")
            case .couldNotJoin:
                return String(localized: "Couldn't assemble the narration.")
            case .tooLong:
                return String(localized: "That narration is too long.")
            }
        }
    }
}
