//
//  StudioVoice.swift
//  Mi Speaks
//
//  The Kokoro voices Mi Speaks offers, and where their files live.
//
//  Kokoro ships 54 voices across 8 languages, but only English is actually
//  usable: the bundled Misaki G2P is English-only, and there is no German or
//  Korean voice at all. So this catalog is the 28 English voices, and the
//  other languages stay on the system synthesizer until a G2P for them exists.
//
//  A voice is a 510 KB style-vector pack, downloaded on demand. Two packs can
//  be averaged (`VoiceLoader.loadVoiceBlend`), which produces a genuinely new
//  speaker halfway between them rather than an effect over the audio — that is
//  the mechanism a "tune this voice" feature would use.
//

import Foundation

struct StudioVoice: Identifiable, Equatable, Hashable {
    /// Kokoro's own identifier, e.g. "af_heart". Also the .npy filename.
    let id: String
    let displayName: String
    let accent: Accent
    let isFemale: Bool

    enum Accent: String, CaseIterable {
        case american
        case british

        var label: String {
            switch self {
            case .american: return String(localized: "American")
            case .british: return String(localized: "British")
            }
        }
        /// Which Misaki lexicon and phoneme inventory the voice expects.
        var isBritish: Bool { self == .british }
        var languageCode: String { self == .british ? "en-GB" : "en-US" }
    }
}

extension StudioVoice {

    /// Ordered best-first within each group, from listening to all 28.
    static let all: [StudioVoice] = [
        // American female
        .init(id: "af_heart", displayName: "Heart", accent: .american, isFemale: true),
        .init(id: "af_bella", displayName: "Bella", accent: .american, isFemale: true),
        .init(id: "af_nicole", displayName: "Nicole", accent: .american, isFemale: true),
        .init(id: "af_aoede", displayName: "Aoede", accent: .american, isFemale: true),
        .init(id: "af_kore", displayName: "Kore", accent: .american, isFemale: true),
        .init(id: "af_sarah", displayName: "Sarah", accent: .american, isFemale: true),
        .init(id: "af_nova", displayName: "Nova", accent: .american, isFemale: true),
        .init(id: "af_sky", displayName: "Sky", accent: .american, isFemale: true),
        .init(id: "af_alloy", displayName: "Alloy", accent: .american, isFemale: true),
        .init(id: "af_jessica", displayName: "Jessica", accent: .american, isFemale: true),
        .init(id: "af_river", displayName: "River", accent: .american, isFemale: true),
        // American male
        .init(id: "am_michael", displayName: "Michael", accent: .american, isFemale: false),
        .init(id: "am_puck", displayName: "Puck", accent: .american, isFemale: false),
        .init(id: "am_fenrir", displayName: "Fenrir", accent: .american, isFemale: false),
        .init(id: "am_adam", displayName: "Adam", accent: .american, isFemale: false),
        .init(id: "am_echo", displayName: "Echo", accent: .american, isFemale: false),
        .init(id: "am_eric", displayName: "Eric", accent: .american, isFemale: false),
        .init(id: "am_liam", displayName: "Liam", accent: .american, isFemale: false),
        .init(id: "am_onyx", displayName: "Onyx", accent: .american, isFemale: false),
        .init(id: "am_santa", displayName: "Santa", accent: .american, isFemale: false),
        // British female
        .init(id: "bf_emma", displayName: "Emma", accent: .british, isFemale: true),
        .init(id: "bf_alice", displayName: "Alice", accent: .british, isFemale: true),
        .init(id: "bf_isabella", displayName: "Isabella", accent: .british, isFemale: true),
        .init(id: "bf_lily", displayName: "Lily", accent: .british, isFemale: true),
        // British male
        .init(id: "bm_george", displayName: "George", accent: .british, isFemale: false),
        .init(id: "bm_daniel", displayName: "Daniel", accent: .british, isFemale: false),
        .init(id: "bm_fable", displayName: "Fable", accent: .british, isFemale: false),
        .init(id: "bm_lewis", displayName: "Lewis", accent: .british, isFemale: false),
    ]

    /// The voice a first-time listener hears. Chosen by ear across the set.
    static let `default` = "af_heart"

    static func voice(id: String) -> StudioVoice? {
        all.first { $0.id == id }
    }

    /// Whether `id` names a Studio voice — used to route a picker selection to
    /// the right engine, since system voices are identified by display name
    /// ("Samantha") and Studio voices by Kokoro id ("af_heart").
    static func isStudioVoice(_ id: String) -> Bool {
        if all.contains(where: { $0.id == id }) { return true }
        // A blend. Every component must be a catalog voice: the id can arrive
        // from outside the app (an Ari job file, shared defaults) and each
        // component is spliced into a file path under the voices folder.
        guard id.contains(",") else { return false }
        let parts = id.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        return parts.count >= 2 && parts.allSatisfy { voice(id: $0) != nil }
    }

    /// Voices making up a selection, which may be a blend ("af_heart,am_michael").
    static func components(of id: String) -> [StudioVoice] {
        id.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .compactMap(voice(id:))
    }

    /// Phonemes for names that neither Misaki's lexicon nor the CMUdict
    /// supplement knows. Without these the preview says "Hi, I'm ." — the name
    /// is not mispronounced, it is DELETED, because the G2P drops what it
    /// cannot resolve. Kokoro named two of its voices after a Muse and a Norse
    /// wolf; everything else in the set is either an English word or a name
    /// CMUdict carries.
    var pronunciation: String? {
        switch id {
        case "af_aoede": return "Aˈidi"      // ay-EE-dee
        case "am_fenrir": return "fˈɛnɹiɹ"   // FEN-reer
        default: return nil
        }
    }

    /// The name written the way the engine should read it — Misaki's own
    /// inline-phoneme markup when we have to spell it out, the plain name
    /// otherwise.
    var spokenName: String {
        guard let pronunciation else { return displayName }
        return "[\(displayName)](/\(pronunciation)/)"
    }

    /// A blend inherits its accent from the first component, since that is
    /// what decides which lexicon phonemizes the text.
    static func accent(of id: String) -> Accent {
        components(of: id).first?.accent ?? .american
    }
}

/// Where the downloaded model and voice packs live on disk.
enum StudioVoiceStore {
    /// Application Support, not Caches: a 310 MB download the user waited for
    /// must not be evicted under disk pressure. Excluded from backup so it
    /// never lands in the user's iCloud or iTunes backup.
    static var root: URL {
        #if DEBUG
        if UITestMode.isActive { return UITestMode.studioVoicesDirectory }
        #endif
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("StudioVoices", isDirectory: true)
    }

    static var configURL: URL { root.appendingPathComponent("config.json") }
    static var weightsURL: URL { root.appendingPathComponent("kokoro-v1_0.safetensors") }
    static var voicesDirectory: URL { root.appendingPathComponent("voices", isDirectory: true) }

    static func voiceURL(for id: String) -> URL {
        voicesDirectory.appendingPathComponent("\(id).npy")
    }

    /// The shared model, without which no Studio voice can speak.
    static var isModelInstalled: Bool {
        // Nothing to download in the simulator, where the stand-in engine
        // speaks instead. Simulator-only by construction; see StudioVoiceStub.
        if StudioVoiceStub.isActive { return true }
        let manager = FileManager.default
        guard manager.fileExists(atPath: configURL.path) else { return false }
        let size = (try? weightsURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        // A partial download leaves a short file behind; treat it as absent.
        return size > 100_000_000
    }

    static func isVoiceInstalled(_ id: String) -> Bool {
        let parts = components(of: id)
        // Only catalog ids ever name a file: never let an id steer the path.
        guard !parts.isEmpty, parts.allSatisfy({ StudioVoice.voice(id: $0) != nil }) else { return false }
        if StudioVoiceStub.isActive { return true }
        return parts.allSatisfy {
            let size = (try? voiceURL(for: $0).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return size > 1_000
        }
    }

    private static func components(of id: String) -> [String] {
        id.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    static func prepareDirectories() throws {
        try FileManager.default.createDirectory(
            at: voicesDirectory, withIntermediateDirectories: true
        )
        var url = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    /// Bytes currently occupied, for a settings row that offers to free it.
    static var installedBytes: Int64 {
        if StudioVoiceStub.isActive { return StudioVoiceStub.installedBytes }
        guard let walker = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in walker {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    static func removeAll() throws {
        try FileManager.default.removeItem(at: root)
    }
}

/// Whether the reader may use Studio Voices at all.
///
/// Off by default and behind Premium. The flag exists so the neural path can
/// ship dark and be switched on once it has been lived with — the live
/// `AVSpeechSynthesizer` path stays the default and is untouched by it.
enum StudioVoiceSettings {
    nonisolated(unsafe) private static let defaults = EntitlementManager.userDefaults
    private static let enabledKey = "MiSpeaks.studioVoicesEnabled"

    #if STUDIO_TIMING
    nonisolated(unsafe) private static var lastRefusal: String?
    #endif

    /// On unless something has explicitly turned it off.
    ///
    /// This was a staged-rollout gate that defaulted OFF in Release ("Release
    /// still defaults off") and ON in Debug, to be flipped at launch. It never
    /// was, and nothing in the app writes the key — there is no switch — so
    /// every Release build had Studio Voices permanently disabled with no way
    /// to enable them. The picker and the previews don't consult this flag, so
    /// a subscriber could choose Bella, hear her preview, press Play, and get
    /// the system voice in silence. Every Debug install masked it.
    ///
    /// The default is now the same in every configuration, because a
    /// difference here is precisely what made the shipping build untestable
    /// from a development one. The setter remains for a kill switch.
    static var isEnabled: Bool {
        get {
            guard defaults.object(forKey: enabledKey) != nil else { return true }
            return defaults.bool(forKey: enabledKey)
        }
        set { defaults.set(newValue, forKey: enabledKey) }
    }

    /// Everything that has to be true before a Studio voice can speak.
    ///
    /// Premium is part of it: Studio Voices are the paid feature, and the
    /// entitlement is read from the same verified store the rest of the app
    /// uses rather than trusted from a cached flag alone.
    static func canUse(voice: String, hasPremium: Bool) -> Bool {
        let result = isEnabled
            && hasPremium
            && StudioEngine.isAvailable
            && StudioVoice.isStudioVoice(voice)
            && StudioVoiceStore.isModelInstalled
            && StudioVoiceStore.isVoiceInstalled(voice)
        #if STUDIO_TIMING
        if !result {
            // WHICH condition refused, not merely that one did: playback
            // falling back to the system voice looked like an engine fault and
            // was not one.
            var why: [String] = []
            if !isEnabled { why.append("disabled-in-settings") }
            if !hasPremium { why.append("no-premium") }
            if !StudioEngine.isAvailable { why.append("engine-unavailable") }
            if !StudioVoice.isStudioVoice(voice) { why.append("not-a-studio-voice") }
            if !StudioVoiceStore.isModelInstalled { why.append("model-not-installed") }
            if !StudioVoiceStore.isVoiceInstalled(voice) { why.append("voice-not-installed") }
            let line = "\(voice): \(why.joined(separator: ", "))"
            // Views evaluate this every frame; record a refusal once per
            // change of reason rather than burying the trace in repeats.
            if line != lastRefusal {
                lastRefusal = line
                StudioTiming.mark("studio gate REFUSED", line)
            }
        } else {
            lastRefusal = nil
        }
        #endif
        return result
    }
}

/// The system voice that carries on when a Studio voice can't.
///
/// Studio audio can only be generated while the app is in front. With the
/// screen off, a passage that wasn't prepared used to be the end of listening:
/// the reader stopped and iOS suspended it. System voices speak anywhere, so
/// listening continues in one — and the reader then offers to prepare the
/// document so the Studio voice carries it next time.
enum SystemFallbackVoice {

    /// The last system voice the user chose, kept when they switch to a
    /// Studio voice (which replaces the only voice setting).
    static let preferredKey = "MiSpeaks.preferredSystemVoice"

    /// The user's own last system voice if it's still installed; otherwise the
    /// best-sounding voice in the Studio voice's accent, then in its language.
    /// Personal voices are only used when they were the user's own choice.
    static func choose<V: VoiceDescribing>(
        forStudio studioID: String, preferred: String?, from voices: [V]
    ) -> V? {
        if let preferred, !StudioVoice.isStudioVoice(preferred),
           let own = voices.first(where: { $0.voiceName == preferred }) {
            return own
        }
        let accent = StudioVoice.accent(of: studioID).languageCode
        let candidates = voices.filter { !$0.isPersonal && !StudioVoice.isStudioVoice($0.voiceName) }
        let bestFirst: (V, V) -> Bool = {
            VoiceCatalog.qualityRank($0.voiceQuality) > VoiceCatalog.qualityRank($1.voiceQuality)
        }
        if let exact = candidates.filter({ $0.voiceLanguage == accent }).sorted(by: bestFirst).first {
            return exact
        }
        let language = String(accent.prefix(2))
        return candidates.filter { $0.voiceLanguage.hasPrefix(language) }.sorted(by: bestFirst).first
    }
}
