# Studio Voices — launch surface checklist

Studio Voices is the first genuinely compelling reason to subscribe this app
has ever had, so the launch has to land on every surface at once, not just in
the binary. Tracked here because the work spans three repos and App Store
Connect.

Nothing below is done. The engine exists (`KokoroSpeechEngine`) but is not
reachable from the UI yet; see the phase list at the bottom.

## 0. Version: this is 2.0.0

Currently 1.6.2 (build 34). Studio Voices plus the free-tier rework plus the
rebuilt paywall is a major release, and the version number is part of the
marketing — "Mi Speaks 2" gives the store listing, the site and any writeup
something to point at, where 1.7 would not.

- [ ] `MARKETING_VERSION` → **2.0.0** at release time, not before. A version
      bump on main while the feature is half-built makes every intermediate
      TestFlight build claim to be v2.
- [ ] Xcode Cloud sets the build number from the run number, so nothing to do
      there beyond confirming it lands above the current 34.
- [ ] CHANGELOG gets a `## [2.0.0]` heading when the version bumps.

## 0.5 SHIP BLOCKER: we do not host the voice model

The 310 MB model and the 28 voice packs are downloaded from
`huggingface.co/mweinbach/Kokoro-82M-Swift` — **one individual's account, a few
hundred downloads, no institutional backing.** If it is renamed, emptied or
rate-limited, every NEW install of Mi Speaks loses the ability to get voices.
Existing installs keep working, which makes it the kind of failure that is
invisible until it is widespread.

The weights are Apache-2.0, so redistributing them ourselves is permitted with
attribution. Three options, best first:

- [ ] **On-demand resources (ODR).** Apple hosts the files, up to 2 GB per tag,
      no bandwidth cost, no third party, and it is the mechanism iOS provides
      for exactly this. Adds build-time asset-pack configuration and
      `NSBundleResourceRequest` plumbing. Correct answer for an App Store app.
- [ ] **Our own hosting** — a GitHub Release asset (free, 2 GB per file, and
      the pattern the Haven site already uses) or R2/S3 behind wemiller.com.
      Simplest change: it is one entry at the front of
      `StudioVoiceInstaller.baseURLs`, which is already a fallback list.
- [ ] Leave HuggingFace first and ours as fallback. Cheapest, and still leaves
      first-run reliability in someone else's hands.

Done already: the installer verifies the model and config against pinned
**SHA-256** digests and deletes anything that does not match, so a corrupted
or altered download cannot be left behind looking installed. `baseURLs` is a
list tried in order, so adding a mirror is a one-line change.

- [ ] Pin voice-pack hashes too, or decide deliberately not to (a wrong pack
      sounds wrong rather than breaking).

## 1. App Store Connect

- [ ] **Description** rewritten around the voice. The current copy leads with
      "listen and read along to various media", which describes a utility.
      Studio Voices is the headline: neural voices that run entirely on device,
      28 of them, blendable, with the word highlight driven by the model's own
      timing rather than guessed.
- [ ] **Subtitle** (30 chars, currently "Read your PDFs and books aloud").
      Candidate: "Neural voices, fully offline" (28).
- [ ] **Keywords** — add the terms people actually search for here: neural,
      natural voice, offline tts, audiobook voice. 100-char budget, so
      something has to come out.
- [ ] **What's New** — the voice, the free trial, and the offline preparation.
- [ ] **Promotional text** (170 chars, changeable without a build) — use it for
      the trial.
- [ ] **Price**: Yearly 29.99 → **39.99** once Studio Voices ship. This was
      deliberately held back until the value landed; see
      `../CHANGELOG.md`. Lifetime → 99.99 (still pending).
- [ ] **In-app purchase display names / descriptions** still say "Unlocks
      every Premium feature" — fine, but the review screenshot showing what
      Premium unlocks needs replacing.
- [ ] **App size** review, and it needs a real measurement rather than an
      estimate. The vendored package adds ~12 MB of Misaki lexicons and the
      2.6 MB phoneme supplement, and MLX brings its own Metal shader
      libraries, which are not small. The 310 MB model is an on-demand
      download and is NOT bundled. For reference a **Debug** device build of
      the app came out at **169 MB**, which is not representative — a Release
      archive has to be measured before quoting anything, and if it is heavy,
      trimming the British lexicons (6 MB of the 12) is the obvious first cut
      since only 8 of the 28 voices are British.
- [ ] **Localized metadata** — `rocket loc translate "Mi Speaks" --locale big8`
      after the en-US copy settles, then `rocket loc lint`.

## 2. Screenshots

- [ ] New hero shot: the reader mid-sentence with the word highlight, captioned
      with the voice name. This is the shot that sells it.
- [ ] Voice picker showing Studio voices grouped with quality badges.
- [ ] The blend control, if it ships in v1.
- [ ] "Prepare for offline" progress, since that is what makes a commute work.
- [ ] Watch shot IF watch sync ships (see below).
- [ ] Re-capture across the Big 8 via the localized rig wave.
- [ ] **Trap**: the capture rigs run on **simulators**, and MLX aborts in the
      simulator — any screen that renders a Studio voice cannot be captured
      live. Either capture on device, or have the rig play back a pre-rendered
      clip. Do not let this silently produce a screenshot of the system voice
      labelled as a Studio voice.

## 3. wemiller.com/apps/mi-speaks/

Repo: `~/Documents/scripts/blaineam.github.io`. Not a mirrored page, so it is
hand-edited — and editing existing English copy **renames its i18n key**, so
follow the procedure in the portfolio notes (edit, drop `data-i18n`, re-run the
tagger, hand-patch the 8 translated dictionaries in place).

- [ ] Rewrite the feature copy around the voice.
- [ ] **Audio samples on the page** so a visitor can *hear* it before
      downloading. This is the single highest-leverage item on this list and it
      **does not depend on the app shipping** — the voices can be rendered on
      the Mac today with the same engine the app will use. Suggested: one
      paragraph of prose, a row of voice chips, and a small player; plus one
      A/B pair against a stock system voice, because the contrast is the whole
      argument. Keep the clips short and encode to AAC — a page that ships
      megabytes of WAV will feel slower than the app.
      - [ ] Pick the passage (public domain, or original copy — not a book
            still in copyright).
      - [ ] Render 4–6 voices covering American/British and female/male.
      - [ ] Decide whether the A/B comparison names the system voice. Probably
            not by name; "a built-in voice" avoids picking a fight with Apple's.
- [ ] Update the FAQ: what the download is, that it works offline, that it is
      Premium, and which devices are supported.
- [ ] Availability/EU note stays where it is — FAQ, not the hero.

## 4. In-app

- [ ] Onboarding for the download: size, Wi-Fi suggestion, and the one-time
      warm-up (the first Metal forward costs ~4.8 s on a fresh install).
- [ ] Settings row showing installed size with a way to free it.
- [ ] Paywall copy leading with the voice rather than the library.
- [ ] Help section covering Studio vs system voices.

## 5. Watch

The watch cannot run MLX. But it already plays rendered files and already
syncs, so pre-generated chapters can be pushed to it — which would give the
watch the *same* Studio voice as the phone rather than the system voice it uses
today.

- [ ] Encode prepared clips to AAC before transfer. At 24 kHz mono, PCM is
      ~173 MB/hour against roughly 15 MB/hour for AAC, so this is required
      rather than an optimisation.
- [ ] Transfer via `WCSession.transferFile` (background, opportunistic), with
      word timings as a small sidecar so the watch highlight still works.
- [ ] Budget watch storage per chapter, and evict behind the playhead.

## Phase status

1. **Done** — `SpeechEngine`, `SystemSpeechEngine`, `RenderAheadBuffer`,
   `PhonemeSupplement`.
2. **Done** — vendored Kokoro, `KokoroSpeechEngine`, `StudioVoice`,
   `StudioVoiceStore`.
3. **Next** — model installer (310 MB, progress, cancel, resume), then a debug
   entry point so the voice can be heard inside the app end-to-end.
4. Playback from disk behind a flag: transport, seeking, remote command centre,
   widget feed, progress sync.
5. Product surface: picker, Premium gating, prepare-for-offline.
6. This checklist.
