# Mi-Speaks

Text-to-speech reader for iPhone, iPad, and Apple Watch. Paste text, import a
PDF, or snap a photo of a page (Vision OCR) — Mi Speaks reads it aloud with
any installed system voice, highlights the words as it speaks, and syncs your
library and reading position across devices via iCloud.

## Features

- Natural on-device speech (AVSpeechSynthesizer), including Personal Voice
  on iPhone/iPad (per-device authorization; watchOS can't synthesize
  personal voices, so the watch never lists them)
- Voice pickers filtered to your language (with a Show All Languages
  toggle) and per-voice spoken previews; voice changes apply mid-sentence.
  Rows are badged and ranked by quality (**Premium → Enhanced → Compact**)
  within each language group — iOS preinstalls only Compact voices, so a
  fresh device otherwise presents its worst voice as equal to its best. A
  dismissible banner offers Apple's free Enhanced/Premium downloads while
  the device has nothing better in the user's language
- Optional ElevenLabs voices (Premium) with the user's own API key: opt-in,
  generated just ahead of listening, saved on the device for free replay.
  These need a connection; the text being read is sent to ElevenLabs. Not
  available for audio export. Free ElevenLabs accounts are limited by
  ElevenLabs to non-commercial use
- Sentence-focused reader with live word highlighting
- Import from text, PDF (PDFKit), images (Vision OCR), and the share sheet
- Saved speeches library with cross-device iCloud sync — free keeps
  `FreeTier.savedSpeechLimit` (3) speeches with their resume positions,
  Premium is unlimited
- Playback speeds 0.5×–2× + Turbo (Premium)
- Export speeches to audio files, fully offline (Premium)
- Spotlight search of speech content with jump-back-in deep links
- Shortcuts/Siri App Intents: import, play/pause/resume, set voice/speed,
  render text or sentence ranges to audio files, get/set settings. The two
  App Shortcuts (Play, Import) carry spoken invocation phrases in all nine
  languages via `AppShortcuts.xcstrings` — Siri matches phrases literally, so
  each locale gets idiomatic utterances rather than translated English
- Resume Reading widget (home screen + lock screen, small through large)
  with Smart Stack relevance — brand-pink in every state (the shared
  `AccentColor` asset, read by name so the WidgetKit accent override can't
  turn it system-blue). While speech plays, the medium/large sizes flip to a
  read-along face showing the sentence being spoken with the current word
  drawn on a filled pink background (same treatment as the app's reader and
  the watch app); the per-word highlight advances on throttled foreground
  timeline reloads, degrading to sentence granularity when backgrounded
- Apple Watch app: standalone read-only player that plays through the built-in
  speaker by **synthesizing each sentence to a temp file** with
  `AVSpeechSynthesizer.write(_:toBufferCallback:)` and **playing the file with
  `AVAudioPlayer`** — the approach that actually drives the wrist speaker on
  Apple Watch Series 4+ (live `speak()` does not, a documented limitation) — on
  the app's `.playback`/`.default` audio session (synchronous `setActive(true)`,
  `UIBackgroundModes=[audio]`). Live word highlighting in brand pink is driven by
  `willSpeakRange` markers captured during the render and replayed against
  `AVAudioPlayer.currentTime`. A small always-on status line reports the actual
  audio output route (`Speaker` vs. a Bluetooth port), render, session, and
  playing state. Includes two-way progress sync

## Architecture

| Piece | Role |
| --- | --- |
| `SpeakEasy` | iOS playback engine (sentence-chained synthesis, highlights, export) |
| `SpeechesManager` | Saved speeches metadata (iCloud KVS) + text bodies (iCloud Drive plists via `ADadta`) |
| `SpeechIndexer` | Core Spotlight indexing with `shouldIndex` privacy gate |
| `SentenceParser` | Single source of truth for sentence splitting (reader, intents, watch) |
| `TTSRenderer` | Mockable offline TTS→audio-file rendering used by intents |
| `VoiceCatalog` | Shared voice-list policy (locale filter, quality ranking, Personal Voice gating) |
| `FreeTier` | What a non-subscriber gets (in `EntitlementManager.swift`) |
| `PhonemeSupplement` | CMUdict-derived pronunciations for words a neural G2P doesn't know (dormant until Studio Voices ship) |
| `SpeechEngine` / `SystemSpeechEngine` | The seam between "what speaks" and the reader; engines return rendered clips + word timings |
| `RenderAheadBuffer` | Keeps upcoming sentences rendered to disk ahead of the playhead, and stops dead when rendering is not permitted |
| `KokoroSpeechEngine` / `StudioVoice` | Kokoro-82M neural voices (Premium, on device, 28 English voices) |
| `ElevenLabsSpeechEngine` / `ElevenLabsAccount` / `ElevenLabsAudioCache` | ElevenLabs voices (in `ElevenLabsVoices.swift`): permission and key gate, saved audio, and stop-on-failure so the render-ahead buffer never skips text. The API client is MillerKit's `ElevenLabsVoice` |
| `StudioVoiceInstaller` | On-demand download of the ~310 MB model and the voice packs |
| `ClipPlayer` | Plays pre-rendered clips and drives the same reader state the live path does |
| `PDFStructure` / `PDFImporter` | Per-page character ranges + chapters (outline, or detected headings) |
| `PDFStore` | Keeps imported PDFs so a speech can be shown on its original page |
| `PDFPageReaderView` | The real page with the spoken word highlighted in place |
| `PreparedAudioStore` / `DocumentPreparer` | "Prepare for Offline" — a whole document rendered ahead and kept |
| `StorageSettingsView` | What the app is keeping (model, PDFs, prepared audio) and how to reclaim it |
| `VoicePreviewer` | "Hi, I'm <name>." voice previews on a private audio session |
| `ProgressSyncStore` | Cross-device progress (LWW over iCloud KVS) |
| `SpeechCloudStore` | CloudKit private-DB mirror of speech text for the watch |
| `Mi Speaks Widgets` | Resume Reading widget extension (resume + read-along faces) |
| `WidgetBridge` / `LastReadStore` | App→widget feed (app-group snapshot, timeline reloads, Smart Stack relevance) |
| `Mi Speaks Watch` | watchOS app (list + player + reader animation) |
| `Mi Speaks Share` | Share extension (text/HTML → speech queue) |

## Free vs Premium

Reading is free and unlimited in length. Free used to be capped at **255
characters**, which meant an imported PDF book arrived as two sentences and
the paywall fired before the app had demonstrated anything — it converted
nobody. Premium now sells the library, export and speed instead of selling
the ability to read a document at all.

| | Free | Premium |
| --- | --- | --- |
| Document length | unlimited | unlimited |
| Import (PDF, OCR, share sheet) | ✓ | ✓ |
| Word highlighting, reader, widget | ✓ | ✓ |
| Saved library | 3 speeches | unlimited |
| Playback speed / Turbo | 1× | 0.5×–2× + Turbo |
| Audio export | — | ✓ |

The **Yearly** subscription carries a **7-day free trial** (introductory offer,
all 175 priced territories); Monthly has none (owner rule 2026-12-13: free
trials belong on yearly plans only). Lifetime is a non-consumable kept deliberately as the
"I don't want another subscription" option.

Saving progress, the Resume Reading widget feed and launch restore are gated
on **library membership**, not on the entitlement — free users have a library
now. Note that `SpeechesManager.update(id:speech:)` *adds* when the id is
unknown, so every call site that can reach it must be gated or a free library
grows without limit.

## Targets

- **Mi Speaks** — iOS/iPadOS app (iOS 26+)
- **Mi Speaks Share** — share extension
- **Mi Speaks Widgets** — WidgetKit extension
- **Mi Speaks Watch** — watchOS 26 app (embedded, runs independently)
- **Mi SpeaksTests / Mi SpeaksUITests** — unit and UI tests
- **Mi Speaks WatchUITests** — watch UI tests (shared scheme "Mi Speaks Watch")

`Localizable.xcstrings` is a member of the app, Widgets and Watch targets. Each
is a separate bundle, so a target left out of that membership resolves nothing
and renders English no matter how complete the catalog is — the Share extension
is the deliberate exception, its UI is a storyboard with no localizable strings.

## Building

Open `Mi Speaks.xcodeproj` with Xcode 26+. The project builds in **Swift 6
language mode**; UI-driving types are `@MainActor`, while the speech engine
and render-ahead buffer stay off-actor behind their own locks. Unit tests:

```sh
xcodebuild test -project "Mi Speaks.xcodeproj" -scheme "Mi Speaks" \
  -destination "platform=iOS Simulator,name=iPhone 17" \
  -only-testing "Mi SpeaksTests" -parallel-testing-enabled NO
```

Tests are hermetic: speech synthesis, Spotlight, iCloud KVS, and CloudKit are
mocked or disabled under XCTest.

The UI suites launch the app with `-UITestMode` (DEBUG builds only; see
`Mi Speaks/Utilities/UITestMode.swift`): the library lives in a throwaway
defaults suite and temp folder seeded from a fixture (`-UITestFixture
empty|default|full|book`), nothing reaches iCloud, CloudKit, StoreKit or the
watch, speech is muted and animations are off. `-UITestPremium`,
`-UITestStudio`, `-UITestVoiceBanner 1|0`, `-UITestVoice` and
`-UITestOpenSpeech <uuid>` set up the rest. The watch app takes the same
`-UITestMode` over its screenshot demo library. The Soren suites (`ui`,
`ipad-ui`, `watch-ui`, and `all-iphone` for the merged unit + UI coverage)
run them on dedicated simulators.

See [CHANGELOG.md](CHANGELOG.md) for release notes.

## License

Mi Speaks is free software under the [GNU AGPL, version 3 or later](LICENSE). Copyright (C) Blaine Miller.
The name, icon and artwork are not part of that license: see [TRADEMARKS.md](TRADEMARKS.md).
Third-party parts keep their own licenses: see [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
Outside contributions need the [contributor agreement](CLA.md).
