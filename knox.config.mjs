// Knox 🦊 audit config for Mi Speaks — a text-to-speech reader for iPhone,
// iPad and Apple Watch. Resolved by `knox audit "Mi Speaks"`. This file lives
// WITH the repo so the audit surface travels with the code.
//
// LAYOUT NOTE: the git repo is NESTED ("Apps/Mi Speaks/Mi Speaks") and Knox's
// co-located lookup only scans one level, so a re-export shim sits at
// "Apps/Mi Speaks/knox.config.mjs". `root` is therefore pinned to THIS file's
// directory. Every path here contains a space — keep quoting.
//
// WHAT MI SPEAKS IS, honestly: the user pastes text, imports a PDF, snaps a
// photo of a page (Vision OCR), or shares a web page / selection into the app;
// AVSpeechSynthesizer reads it aloud with word-level highlighting. Speeches are
// saved to a library that syncs across the user's devices, and Premium features
// (unlimited text, saved speeches, audio export, turbo speed) are unlocked by a
// StoreKit 2 purchase.
//
// Of the four iOS apps wired here, Mi Speaks has by far the WIDEST surface, and
// it is the only one of the four that makes a real outbound network request:
//   1. a StoreKit ENTITLEMENT system — the only paid gate in the group, and
//      therefore the only one with a direct financial-bypass incentive;
//   2. a SHARE EXTENSION that accepts arbitrary text/HTML/URLs from any other
//      app and FETCHES REMOTE URLs over the network (URLSession) to scrape text;
//   3. FOUR distinct persistence paths — the App Group container, iCloud KVS,
//      an iCloud Documents container written through the ADadta plist store, and
//      a CloudKit private-database mirror that feeds the watch;
//   4. FILE PARSERS — PDFKit and Vision OCR — fed by untrusted documents;
//   5. Core Spotlight indexing of speech CONTENT behind a privacy gate.
//
// A prior manual audit (SECURITY_AUDIT.md, 2026-04-06) found 3 critical issues
// here. Spot-checking the current tree shows at least two were remediated —
// EntitlementManager now has verifyEntitlements() against
// Transaction.currentEntitlements, ADadta now routes every path through
// sanitizedKey(), and NSUbiquitousContainerIsDocumentScopePublic is now false.
// Treat that document as history to RE-VERIFY, never as a live finding list.

import { fileURLToPath } from 'node:url';

export default {
  project: 'Mi Speaks',
  root: fileURLToPath(new URL('.', import.meta.url)),

  scope: [
    // The paid gate. The only place in these four apps where an attacker has a
    // direct financial motive.
    'Mi Speaks/Utilities/EntitlementManager.swift',
    'Mi Speaks/Utilities/PurchaseManager.swift',
    'Mi Speaks/Views/PremiumView.swift',
    // The untrusted-input frontier: content arriving from ANY other app, plus
    // the outbound URLSession fetch that scrapes shared web pages.
    'Mi Speaks Share/ShareViewController.swift',
    // Persistence. ADadta writes caller-keyed plists into an iCloud Documents
    // container and deserializes them back; SpeechesManager holds the library
    // metadata; SpeechCloudStore mirrors text into CloudKit for the watch;
    // ProgressSyncStore does last-write-wins over KVS.
    'Mi Speaks/Utilities/ADadta.swift',
    'Mi Speaks/Utilities/SpeechesManager.swift',
    'Mi Speaks/Utilities/SpeechCloudStore.swift',
    'Mi Speaks/Utilities/ProgressSyncStore.swift',
    'Mi Speaks Watch/WatchSpeechStore.swift',
    // Speech CONTENT pushed into a system-wide index behind a `shouldIndex` gate.
    'Mi Speaks/Utilities/SpeechIndexer.swift',
    // The app→widget feed: what leaks onto the lock screen.
    'Mi Speaks/Utilities/WidgetBridge.swift',
    'Mi Speaks/Utilities/LastReadStore.swift',
    // Deep links and routing from widgets, Spotlight and Shortcuts.
    'Mi Speaks/Utilities/AppRouter.swift',
    // The Shortcuts/Siri boundary: import, playback, and rendering text to files.
    'Mi Speaks/AppIntents',
    // Offline TTS→audio-file rendering: where the rendered audio lands.
    'Mi Speaks/Utilities/TTSRenderer.swift',
    'Mi Speaks/Utilities/SpeakEasy.swift',
    // Personal Voice gating — a biometric-adjacent, per-device-authorized asset.
    'Mi Speaks/Utilities/VoiceCatalog.swift',
    // Entitlement reach across all four bundles.
    'Mi Speaks/Mi Speaks.entitlements',
    'Mi Speaks Share/Mi Speaks Share.entitlements',
    'Mi Speaks Widgets/Mi Speaks Widgets.entitlements',
    'Mi Speaks Watch/Mi Speaks Watch.entitlements',
    'Mi-Speaks-Info.plist',
    'PrivacyInfo.xcprivacy',
  ],

  focusAreas: [
    'authz',            // premium entitlement enforcement at every feature gate
    'input-validation', // shared text/HTML/URLs, PDFs, OCR images, plist keys
    'data-at-rest',     // App Group, iCloud Documents plists, rendered audio files
    'data-in-transit',  // the share extension's outbound URLSession fetch
    'privacy',          // Spotlight indexing of speech content, widget lock-screen text
    'platform',         // entitlements, App Group, CloudKit, Personal Voice authorization
    'business-logic',   // cross-device LWW merge; intent gating
  ],

  threatModel: `
    What Mi Speaks holds: whatever the user chose to have read aloud — which in
    practice is correspondence, medical letters, legal documents, and pages
    photographed with the camera. The saved library is therefore a corpus of the
    user's most-attended-to private documents, and it is mirrored to iCloud and
    to a watch.

    Attacker capabilities worth modelling:
      - A NON-PAYING USER ATTACKING THE PAID GATE. Premium state is cached as a
        boolean in the shared App Group UserDefaults suite
        (group.com.blaineam.Mi-Speaks), which is writable by anyone with the
        device filesystem (jailbreak, backup-editing tools). EntitlementManager
        now exposes verifyEntitlements() against Transaction.currentEntitlements
        — the question is whether EVERY feature gate actually re-verifies, or
        whether some still trust the cached bool. Enumerate the gates.
      - A HOSTILE SHARE SOURCE. Any app on the device can push text, HTML, a
        file, or a URL into the share extension. That URL is FETCHED over the
        network by the extension. Scheme filtering (http/https only) and a
        response size cap are present — probe what they miss: redirects to
        private/link-local addresses, redirects to other schemes, decompression
        or encoding tricks, HTML parsing on the fetched body, and whether any
        fetched content can influence a FILE PATH or a persisted key.
      - A HOSTILE DOCUMENT. PDFKit and Vision OCR are fed files the user did not
        author. Parser crashes are a denial of service; anything worse is a
        memory-safety finding.
      - A HOSTILE PLIST IN THE iCLOUD CONTAINER. ADadta stores caller-keyed
        plists in an iCloud Documents container and reads them back. Verify that
        sanitizedKey() is applied on EVERY read/write/remove path (not just the
        ones spot-checked), that deserialization validates types rather than
        trusting the file, and that the document scope is genuinely non-public.
      - AN ATTACKER WITH THE USER'S iCLOUD ACCOUNT. Speech metadata rides KVS,
        text bodies ride iCloud Drive plists AND a CloudKit private database —
        all in the clear. Judge honestly what that exposes; Mi Speaks makes no
        end-to-end-encryption claim, so the finding, if any, is about
        UNDISCLOSED exposure rather than about the sync existing.
      - SOMEONE HOLDING THE LOCKED DEVICE. The Resume Reading widget renders
        actual sentence text — from the user's private documents — on the LOCK
        SCREEN, and the read-along face advances word by word during playback.
        Ask whether that is bounded and whether the user can turn it off.
      - THE SPOTLIGHT INDEX. SpeechIndexer writes speech CONTENT into a
        system-wide index behind a shouldIndex privacy gate. Verify the gate is
        honoured on every write, and that de-indexing actually happens on delete.

    Trust boundaries:
      - The share-extension boundary — untrusted content from arbitrary apps.
      - The network (the only outbound request in any of these four apps).
      - StoreKit: the App Store is the authority on entitlement; the local cache
        is NOT.
      - iCloud KVS, the iCloud Documents container, and the CloudKit private DB.
      - The App Group container shared with the Share, Widgets and Watch bundles.
      - Core Spotlight and the lock screen — outside the app sandbox.

    Crown jewels:
      - The saved speech corpus (the user's private document text) at rest, in
        iCloud, on the watch, in Spotlight, and on the lock screen.
      - Correct enforcement of the premium entitlement.
      - The integrity of the untrusted-input path from share sheet to persisted,
        synced, indexed text.
  `,

  acceptedRisks: [
    { id: 'accepted.icloud-sync-plaintext-by-design', note: 'Cross-device sync of the speech library (KVS metadata + iCloud Drive plists + a CloudKit private-DB mirror for the watch) is a headline Premium feature and is NOT end-to-end encrypted; Mi Speaks makes no E2E claim. Do not flag "data is stored in the user\'s iCloud" on its own. DO flag data landing somewhere the user was never told about, a container with the wrong scope, or content readable outside the user\'s own Apple account.' },
    { id: 'accepted.on-device-tts-and-ocr', note: 'Speech synthesis (AVSpeechSynthesizer, including Personal Voice) and OCR (Vision) run entirely on-device — no text is sent anywhere for synthesis or recognition. Do not model these as cloud calls.' },
    { id: 'accepted.share-extension-fetches-urls', note: 'The share extension deliberately FETCHES a shared http/https URL to scrape its text — that is the feature. Do not flag the fetch itself. DO flag what the existing scheme filter and size cap fail to cover: redirect handling, private/link-local destinations, scheme downgrade across a redirect, and any path where fetched content influences a filename, a storage key, or persisted state.' },
    { id: 'accepted.prior-audit-superseded', note: 'SECURITY_AUDIT.md (2026-04-06) is a PRIOR audit, not current state. Several criticals were remediated: EntitlementManager.verifyEntitlements() now checks Transaction.currentEntitlements, ADadta routes paths through sanitizedKey(), and NSUbiquitousContainerIsDocumentScopePublic is now false. Re-verify each item against today\'s code and report only what is still true — do not restate the old document.' },
    { id: 'accepted.no-backend-no-accounts', note: 'There is no first-party server and no account system; identity is the user\'s Apple ID and the App Store receipt. Do not invent session-management, password or server-side authz findings.' },
  ],

  contextDocs: [
    'SECURITY_AUDIT.md', // prior manual audit — re-verify, do not restate
    'README.md',         // architecture table: what each component is responsible for
  ],
};
