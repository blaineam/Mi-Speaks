//
//  StudioVoiceSource.swift
//  Mi Speaks
//
//  Where the Studio Voices model comes from, in order of preference.
//
//  1. **On-demand resources.** Apple hosts the asset pack, it costs no
//     bandwidth, it cannot be taken down by a third party, and it works on a
//     device that has never reached our servers. This is the right answer for
//     an App Store app — with one real cost, recorded here so it is not a
//     surprise: ODR content must be present at BUILD time, so ~325 MB has to
//     be fetched into the working copy before every archive, including every
//     Xcode Cloud run.
//  2. **Our own mirror** (a GitHub Release asset). Under our control, so a
//     third party cannot break new installs.
//  3. **The community HuggingFace repo.** Last, because it is one
//     individual's account and could disappear.
//
//  ODR content is purgeable by the system, so files are COPIED out of the
//  asset pack into `StudioVoiceStore` and the request is ended immediately.
//  Everything downstream then loads from one place regardless of where the
//  bytes came from.
//

import Foundation

enum StudioVoiceSource {

    /// The Xcode resource tag the model and voice packs are marked with.
    /// Absent from the build until the asset pack is configured, in which case
    /// `fetchFromODR` fails and the mirrors take over.
    static let odrTag = "studio-voices"

    /// Tried in order, when ODR is unavailable.
    ///
    /// **Deliberately just the community repo (owner call, 2026-09-15.)** With
    /// the asset pack configured, Apple serves these files to every normal
    /// install, so this list is a backstop rather than the critical path, and
    /// standing up hosting against a risk ODR has largely retired would be
    /// paying for bandwidth and maintenance up front.
    ///
    /// A verified cold copy of every file lives in iCloud Drive under
    /// "Mi Speaks Voice Model", laid out exactly as a host needs it. If this
    /// URL ever goes away, putting that folder behind any plain HTTPS base and
    /// adding it to the FRONT of this list is the whole fix — the installer
    /// already tries mirrors in order and verifies checksums on arrival.
    static let mirrors: [String] = [
        "https://huggingface.co/mweinbach/Kokoro-82M-Swift/resolve/main/MLX_GPU",
    ]

    /// True when this build actually carries the asset pack. Cheap check:
    /// asking for the tag conditionally does not start a download.
    static func isODRAvailable() async -> Bool {
        await withCheckedContinuation { continuation in
            // `nonisolated(unsafe)` because `NSBundleResourceRequest` predates
            // Sendable and its completion handler is @Sendable, so there is no
            // way to both end the access and satisfy the checker. The assertion
            // is narrow and true: this request is created here, touched only
            // from inside its own handler — which UIKit does not call
            // concurrently — and released immediately after.
            nonisolated(unsafe) let request = NSBundleResourceRequest(tags: [odrTag])
            request.conditionallyBeginAccessingResources { available in
                request.endAccessingResources()
                continuation.resume(returning: available)
            }
        }
    }

    /// Bring the asset pack down (or find it already local) and hand back the
    /// bundle URLs for the files it contains.
    ///
    /// Throws when this build has no such tag, which is the signal to fall
    /// back to a mirror rather than an error worth showing anyone.
    static func fetchFromODR(
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws -> ODRAssets {
        let request = NSBundleResourceRequest(tags: [odrTag])
        request.loadingPriority = NSBundleResourceRequestLoadingPriorityUrgent

        let observation = request.progress.observe(\.fractionCompleted) { progress, _ in
            // ODR reports a fraction, not bytes; scale it so the same UI can
            // show either source.
            let total = Int64(325_000_000)
            onProgress(Int64(progress.fractionCompleted * Double(total)), total)
        }
        defer { observation.invalidate() }

        try await request.beginAccessingResources()
        // Keep the request alive only long enough to copy the files out: the
        // system may purge the pack at any time, and a model the user waited
        // for should not evaporate.
        return ODRAssets(request: request)
    }

    /// The files inside a downloaded asset pack. Ending the request is the
    /// caller's job, once the bytes are safely copied.
    struct ODRAssets {
        let request: NSBundleResourceRequest

        func url(forResource name: String) -> URL? {
            // Voice packs are namespaced by their folder in the bundle.
            let bundle = request.bundle
            let stem = (name as NSString).deletingPathExtension
            let ext = (name as NSString).pathExtension
            return bundle.url(forResource: stem, withExtension: ext)
                ?? bundle.url(
                    forResource: (stem as NSString).lastPathComponent, withExtension: ext
                )
        }

        func finish() {
            request.endAccessingResources()
        }
    }
}
