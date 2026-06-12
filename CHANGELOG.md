# Changelog

All notable changes to Mi Speaks are documented here.

## Unreleased

### Fixed (build 26)
- **Watch standalone library**: the iPhone now bulk-mirrors EVERY speech body
  into the watch's CloudKit mirror on launch and on library change — a
  one-shot whole-library migration plus incremental hash-diffed top-ups,
  batched (20 records/op) with per-record success tracking so offline
  failures retry on the next pass. Previously a body only mirrored when that
  speech was saved on the phone, so the watch couldn't cold-load older
  speeches without opening them on iPhone first.
- **Watch silent play**: the player only speaks AFTER the asynchronous
  watchOS audio-session activation completes (`.playback`/`.spokenAudio`,
  `usesApplicationAudioSession`), instead of racing it — fixing no-sound
  playback through the watch speaker when no Bluetooth route was connected.
  Activation failures and missing content now surface as a visible error
  state instead of silence.
- **Watch Smart Stack truthfulness**: playback publishes title, playing vs.
  paused rate, and progress to `MPNowPlayingInfoCenter` and answers remote
  commands (play/pause/toggle + next/previous sentence), so the system Now
  Playing tile reflects the real state.

### Changed (build 26)
- **Watch player redesign**: full-screen reader (current sentence prominent,
  neighbors dimmed, auto-scroll keeps it centered), digital-crown scrubbing
  through sentences with haptic detents (debounced resume at the landing
  sentence), skip back/forward sentence buttons and a centered bottom-bar
  transport, plus a playback-settings sheet for voice and speed (0.5×–2×,
  watch-local, applied from the next sentence).

### Internal
- **36 new hermetic unit tests** (307 total): cloud-mirror upsert planning
  (hash diffing, one-shot migration, batching), the scrub model (crown
  detents, skip, paused/idle edge cases), silent-play guard rails,
  voice/speed utterance mapping, and Now Playing state mapping.
- **Integer build numbers**: `CURRENT_PROJECT_VERSION` migrated from dotted
  `1.0.24` to integer `25` across all targets/configs (app, Share, Widgets,
  Watch, tests). First segment 25 > 1, so the new build sorts above every
  prior dotted build on the App Store Connect train.
- **Coverage ratchet**: `scripts/coverage-check.sh` runs the hermetic unit
  suite with code coverage and fails below `MIN_COVERAGE` (50% of app-logic
  lines — view bodies, share-extension UI, and generated code are explicitly
  excluded; see the script header). Wired into the local archive pipeline via
  `PREBUILD_CMD` in `.local-ci.conf`. Raise the ratchet as coverage grows;
  never lower it.
- **LastReadStore tests**: 5 hermetic round-trip/corruption tests for the
  app↔widget last-read bridge (was 0% covered).

### Added
- **Watch App Store screenshots**: the watch app gained a gated screenshot
  flow (`-MiSpeaksScreenshotScene player|list`, mirroring the phone's
  `-MiSpeaksScreenshotMode`) that loads a fictional demo library straight into
  the local text cache — no iCloud KVS, CloudKit, or progress-sync traffic,
  and the user's synced speeches are never shown. The player scene stages the
  reader animation mid-word (silently, via
  `WatchPlayerModel.primeForScreenshot`). `Tools/capture_screenshots.sh` gained
  a `watch` leg (Apple Watch Series 11 46mm simulator, native 416x496 — the
  ASC `APP_WATCH_SERIES_10` size, into `screenshots/watch-46mm/`), a device
  filter argument, and Mac-mute around capture windows only;
  `docs/appstore-screenshots/MiSpeaks-watch.monkr` (rose-gold Series 11 frame
  on the Coral Voice gradient) frames the set via the shared Monkr pipeline.

## 1.5.0 — 2026-06-11

### Added
- **Spotlight search**: saved speeches are indexed by their content (title +
  text, size-capped). Tap a result to jump straight back into the speech,
  ready to play. Indexing flows through an engine-level `shouldIndex` gate so
  future privacy rules have a single enforcement point.
- **Deep links**: new `mispeaks://speech/<uuid>?play=1` URL scheme.
- **App Intents** (Shortcuts/Siri, all chainable):
  - *Import Content* — text, plain-text/PDF file, or image (OCR) → saved speech
  - *Play / Pause / Resume Speech* — background-capable audio intents
  - *Set Voice* (by name, dynamic over installed voices) and *Set Playback Speed*
  - *Render Text to Audio* — text or saved speech + voice-by-name + rate →
    CAF audio file, fully offline
  - *Export Speech Section* — render a sentence range (numbering matches the
    reader) to an audio file
  - *Get/Set Setting* over a curated allowlist (premium status is read-only)
  - App Shortcuts for Play and Import
- **Resume Reading widget**: home screen small/medium + lock screen
  circular/rectangular/inline. Shows the last speech and progress, deep links
  back into playback, and donates Smart Stack relevance while a speech is
  partially read.
- **Apple Watch app** (watchOS 26): standalone, read-only player.
  - Speech list and playback progress sync via iCloud key-value storage;
    speech text mirrors through a CloudKit private database (with on-watch
    caching for offline reading).
  - On-watch speech synthesis with background audio (keeps reading
    wrist-down; speaker or Bluetooth).
  - Reader animation: the word being spoken is highlighted live.
  - Progress syncs both ways (speech id + character offset + timestamp,
    last-writer-wins) so iPhone and watch resume each other seamlessly.

### Changed
- Selected voice and playback speed now persist app-wide (previously
  per-window) so Shortcuts and the app stay in sync.
- Sentence parsing unified into a single shared parser used by the reader,
  the export intents, and the watch player.

### Fixed
- Audio export now produces a real AAC/MPEG-4 file matching its `.m4a`
  extension (it previously wrote raw PCM in a CAF container under a `.m4a`
  name, which some players refused) — and it's much smaller. All exports now
  go through the chunked pipeline, so short texts also wait for synthesis to
  finish before the share sheet appears and show the export progress UI.
  (The *Render Text to Audio* intent still intentionally outputs CAF.)
- Image-to-text import could hang when OCR found no text.

## 1.4.4

- Security patch release (crash vectors, Swift 6 concurrency warning).

## Earlier

- See git history.
