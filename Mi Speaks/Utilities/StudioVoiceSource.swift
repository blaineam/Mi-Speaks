//
//  StudioVoiceSource.swift
//  Mi Speaks
//
//  Where the Studio Voices model comes from, in order of preference.
//
//  1. **An Apple-hosted Background Assets pack.** Apple hosts it, it costs no
//     bandwidth, it cannot be taken down by a third party, and it works on a
//     device that has never reached our servers.
//  2. **The community HuggingFace repo.** A backstop, because it is one
//     individual's account and could disappear.
//
//  This used to be On-Demand Resources, which had the same first-party
//  hosting but two costs Background Assets does not:
//
//  * ODR content must be present at BUILD time, so ~325 MB had to be fetched
//    into the working copy before every archive, including every Xcode Cloud
//    run. An asset pack is uploaded to App Store Connect separately from the
//    build, so the build no longer touches the model at all.
//  * ODR ties a pack to an app *version* — Apple's own words are that the
//    system "does not have any notion of understanding whether the files in
//    an asset pack are identical across app versions" — so all 325 MB came
//    down again after every single app update. An asset pack is versioned
//    independently and is fetched once.
//
//  ODR is also deprecated as of iOS 27.
//
//  Asset-pack content is still copied out into `StudioVoiceStore` rather than
//  read in place: Background Assets never exposes a path, only `Data` or a
//  file descriptor, and MLX needs a path. Everything downstream then loads
//  from one place regardless of where the bytes came from.
//

import BackgroundAssets
import Foundation
import System

enum StudioVoiceSource {

    /// The asset-pack identifier, as uploaded to App Store Connect. Must match
    /// `assetPackID` in `Tools/asset-packs/studio-voices.json`. Plain name, not
    /// reverse-DNS: App Store Connect rejects an identifier containing dots,
    /// and it is scoped to the app already.
    static let assetPackID = "studio-voices"

    /// Where the files sit *inside* the pack.
    ///
    /// `ba-package` preserves the directory structure of the `fileSelectors`
    /// paths in the manifest, so a manifest entry of
    /// `Resources/StudioVoices/config.json` is addressed by that same relative
    /// path — not by its base name. Asking for a bare "config.json" throws
    /// "No file was found at config.json" *after* the whole 325 MB has come
    /// down, which is a miserable way to find this out.
    static let packSubdirectory = "Resources/StudioVoices"

    /// Tried when the asset pack is unavailable.
    ///
    /// **Deliberately just the community repo (owner call, 2026-09-15.)** With
    /// the asset pack configured, Apple serves these files to every normal
    /// install, so this list is a backstop rather than the critical path, and
    /// standing up hosting against a risk first-party hosting has largely
    /// retired would be paying for bandwidth and maintenance up front.
    ///
    /// A verified cold copy of every file lives in iCloud Drive under
    /// "Mi Speaks Voice Model", laid out exactly as a host needs it. If this
    /// URL ever goes away, putting that folder behind any plain HTTPS base and
    /// adding it to the FRONT of this list is the whole fix — the installer
    /// already tries mirrors in order and verifies checksums on arrival.
    static let mirrors: [String] = [
        "https://huggingface.co/mweinbach/Kokoro-82M-Swift/resolve/main/MLX_GPU",
    ]

    /// Brings the asset pack down, or finds it already local, reporting bytes
    /// as it goes.
    ///
    /// Throws when this app has no such pack — a build that predates the
    /// upload, or a TestFlight build whose pack has not finished processing —
    /// which is the signal to fall back to a mirror rather than an error worth
    /// showing anyone.
    static func fetchAssetPack(
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws {
        let manager = AssetPackManager.shared

        // `statusUpdates` carries a `Progress`, and unlike ODR it knows real
        // byte counts, so the UI no longer has to scale a fraction against a
        // hardcoded size.
        let watcher = Task {
            for await update in manager.statusUpdates(forAssetPackWithID: assetPackID) {
                guard case .downloading(_, let progress) = update else { continue }
                let total = progress.totalUnitCount
                guard total > 0 else { continue }
                onProgress(progress.completedUnitCount, total)
            }
        }
        defer { watcher.cancel() }

        let pack = try await manager.assetPack(withID: assetPackID)
        try await manager.ensureLocalAvailability(of: pack)
    }

    /// Copies one file out of the downloaded pack.
    ///
    /// Streamed in 8 MB chunks rather than read whole: the weights are 310 MB
    /// and a device asked to hold all of that resident while it writes may not
    /// have it to spare.
    static func copyFromAssetPack(_ name: String, to destination: URL) throws {
        let source = try AssetPackManager.shared.descriptor(
            for: FilePath("\(packSubdirectory)/\(name)"),
            searchingInAssetPackWithID: assetPackID
        )
        defer { try? source.close() }

        try? FileManager.default.removeItem(at: destination)
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let sink = try FileHandle(forWritingTo: destination)
        defer { try? sink.close() }

        let chunk = 8 * 1024 * 1024
        var buffer = [UInt8](repeating: 0, count: chunk)
        while true {
            let read = try buffer.withUnsafeMutableBytes { try source.read(into: $0) }
            if read == 0 { break }
            try sink.write(contentsOf: Data(buffer[0..<read]))
        }
    }

    /// Releases the pack once its contents are safely copied out. The copy is
    /// what the app uses from then on, so keeping Apple's 310 MB as well would
    /// be paying twice for the same bytes.
    static func releaseAssetPack() async {
        try? await AssetPackManager.shared.remove(assetPackWithID: assetPackID)
    }
}
