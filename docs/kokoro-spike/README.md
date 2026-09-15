# Kokoro-82M spike — Studio Voices for Mi Speaks

Run 2026-09-14 against [mweinbach/kokoro-swift](https://github.com/mweinbach/kokoro-swift)
(Apache-2.0) and [hexgrad/Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M)
(Apache-2.0 weights).

**Verdict: viable, with one blocker that must be fixed before any user hears it.**
Performance and licensing are not problems. The blocker is that the bundled G2P
silently *deletes* words it does not know — 2% of a novel, and overwhelmingly
the proper nouns. The fix is proven below and costs about 0.5 MB.

## Measured performance (Apple M4 Pro, 48 GB, MLX/Metal backend)

| | |
| --- | --- |
| Cold load (310 MB safetensors + voices + 6 MB G2P lexicon) | **0.48 s** |
| First forward pass (Metal kernel compile, once per process) | **0.29 s** |
| Real-time factor, per sentence | **0.063 – 0.096** |
| Real-time factor, 16 s continuous passage | **0.078** |
| Aggregate over 26 s of speech | **RTF 0.081 — 12.3× faster than real time** |

## Measured on device (iPhone 17 Pro Max, iOS 27.0, MLX/Metal)

Run with a throwaway harness installed over the network via `devicectl`.

| | iPhone 17 Pro Max | M4 Pro |
| --- | --- | --- |
| Cold load (310 MB fp32 safetensors) | **0.61 s** | 0.48 s |
| First forward (Metal shader compile) | **4.82 s** on a fresh install, **0.48 s** once cached | 0.29 s |
| RTF, four-sentence burst | **0.315 — 3.2× real time** | 0.081 |
| RTF, sustained over 6 minutes | **0.366 — 16.4 min of audio in 6 min** | — |
| Thermal after 6 minutes flat out | nominal → **fair** (never serious) | — |

Roughly **4× slower than an M4 Pro, and comfortably faster than playback.** A
10-hour book is about 3.7 hours of compute — an overnight-on-a-charger job, not
something a user waits for.

**Memory is the constraint, not speed.** MLX holds a steady 310 MB (the
weights) but **peaks at 1.4 GB per render**, against 2.3–2.9 GB of jetsam
headroom. With MLX's default buffer cache the app was **killed after a single
sentence**, twice. `GPU.set(cacheLimit:)` plus `GPU.clearCache()` after every
render made 175+ consecutive renders run flat at `cache 0MB`. For a
render-ahead pipeline doing hundreds of these back to back this is
load-bearing, not housekeeping — and the 1.4 GB transient is what the app must
survive alongside a PDF and the reader UI.

**Battery: not yet measured.** The one run that completed was on a charger, so
the 95%→95% reading is void. Needs a repeat on battery.

**The first Metal forward costs 4.82 s on a fresh install** (shader
compilation, cached afterwards). That would land on a user's first tap of Play
unless it is warmed during onboarding.

Two harness lessons worth keeping: GPU work must be gated on
`applicationState == .active` or an auto-lock mid-render kills the process, and
heavyweight model loading must be off the main actor or the watchdog does.

## Licensing — clean, and the espeak trap is genuinely avoided

- kokoro-swift: **Apache-2.0**. Kokoro-82M weights: **Apache-2.0**.
- Misaki G2P is bundled as a local Swift package using Apple's
  NaturalLanguage framework plus four JSON lexicons. **No espeak-ng anywhere**,
  so the GPL-3.0 problem that rules out Piper and most Kokoro stacks does not
  apply here.
- CMUdict (the fix below) is **BSD-2-clause**.
- Dependencies are only `mlx-swift` 0.31.3 and `apple/swift-numerics` 1.1.1.
  Note that `BUILD_LIBRARY_FOR_DISTRIBUTION` is known to break swift-numerics,
  so this has to be linked directly rather than through a distribution
  XCFramework.

## Word timings: solved, and no fork needed

Mi Speaks lives on its word highlight, so this was the go/no-go.

`KModel.Output` **already carries `predDur`** — the duration predictor's
per-phoneme frame counts — and Misaki's `G2P` **already returns `[MToken]`**
with per-word text and phonemes (`MToken` even has empty `startTS`/`endTS`
fields). `KPipeline` simply throws both away. Everything needed is `public`, so
`WordTimings.swift` in this directory computes exact word timings **without
patching the package**:

- `KModel.tokenize` is `[0] + phonemes.compactMap { vocab[$0] } + [0]`, one
  duration slot per phoneme character that exists in the vocab. Replaying that
  same compactMap while tracking the owning token recovers the mapping exactly.
- Samples-per-frame is derived at runtime (`audio.count / predDur.sum()`)
  rather than hardcoded from the istftnet config, so a config change can't
  silently skew every highlight.
- Chunking is done on **token** boundaries, not on the joined phoneme string
  the way `KPipeline.chunkPhonemes` does it — a word split across two forward
  passes would produce two partial timings and a seam mid-highlight.

Validated output (`af_heart`, "Elizabeth Bennet had never been more astonished"):
monotonic, gap-free, last word ending 0.175 s before the audio does (trailing
silence). Same result held on a 16 s passage with 48 words.

`VoiceLoader.loadVoiceBlend` also already averages voice packs
(`"af_heart,am_michael"`), so **blendable voices — the tunable pitch/warmth
sliders — are free**, not future work.

## THE BLOCKER: unknown words are deleted, not mispronounced

`Lexicon.callAsFunction` ends in `return (nil, nil)` for anything absent from
the bundled lexicons. There is **no OOV fallback of any kind** — the `getNNP`
letter-spelling machinery exists but is never reached on that path. The
pipeline then passes `unk: ""`, so a nil-phoneme word contributes an empty
string. The word is **silently removed from the phoneme sequence**.

```
"Mr. Darcy walked to Netherfield."
  ->  mˈɪstəɹ  wˈɔkt tu .            # Darcy and Netherfield: gone
```

This is not a mispronunciation you would catch by listening casually; whole
names just vanish. The Swift port's "no Python or espeak needed" is achieved by
**deleting** Python misaki's espeak fallback, not replacing it.

### Measured on Pride and Prejudice (127,228 words)

**2,577 words (2.03%) are silently dropped**, across 187 distinct words:

| | |
| --- | --- |
| `Darcy` | 425× |
| `Bennet` | 332× |
| `Bingley` | 306× |
| `Wickham` | 199× |
| `Catherine` | 131× |

Also ordinary vocabulary — `gratified`, `withdrew`, `fancied`, `mortified` —
whose *stems* are in the lexicon but whose inflections are not. Full list in
`oov-audit-pride-and-prejudice.tsv`.

### The fix, layered and measured

`build-cmudict-supplement.py` converts CMUdict into Kokoro's phoneme
inventory. **All 126,052 entries convert with zero vocab violations.**

It ships the **whole** dictionary — 2.6 MB raw / 0.8 MB gzipped, parsed in
~0.1 s — not just the 77k words Misaki lacks. That saving was tried and
reverted: the derivation layers resolve a word by looking its PARTS up, and
those parts are ordinary words Misaki does know ("Netherfield" needs "nether" +
"field"), so trimming them broke the exact cases the layers exist for.

| Layer | Drop rate | |
| --- | --- | --- |
| Misaki only (today) | **2.025%** | every character name gone |
| + CMUdict supplement | **0.437%** | Darcy, Bennet, Bingley, Wickham, Catherine, Lizzy, Lucas all restored |
| + suffix morphology over the merged lexicon | **0.384%** | `Bennets`, `Gardiners`, `gentlemanlike` |
| + compound splitting | **0.157%** | `Nether+field`, `Grace+church`, `Long+bourn` |

The order matters: morphology must run **before** compound splitting, or
`Bennets` resolves as `ben+nets` and `pleasanter` as `plea+santer`. Compound
splitting is the weakest layer — it emits two primary stresses per word and
guesses badly on inflections — so it should be last and possibly gated.

The residual ~0.16% is invented place names (`Meryton`, `Bourgh`),
`Hertfordshire`, accented French, and Roman numerals. That tail is what a small
learned char→IPA model (trainable on these same 183k pairs, a few MB as
CoreML) would close, and it is optional rather than blocking.

### How it plugs in — still no fork

Misaki's `preprocess` understands markdown-link syntax where the target is
`/phonemes/`, so Mi Speaks can inject phonemes for OOV words as text:

```
"Mr. [Darcy](/dˈɑɹsi/) walked to [Netherfield](/nˈɛðəɹfˌild/)."
  ->  mˈɪstəɹ dˈɑɹsi wˈɔkt tə nˈɛðəɹfˌild.
```

Verified end to end, with word timings intact and RTF unchanged (0.078 on the
16 s passage). Use Misaki's own **public `Lexicon.isKnown`** to decide what to
annotate, not a re-implementation: a hand-rolled check over the raw JSON
mishandles the variant-dictionary entries and over-annotates, which measurably
*changed* pronunciation (it replaced Misaki's flapped-T `wˈATᵻd` for "waited"
with a stiffer `wˈAtɪd`).

## Other findings

- **`Package.swift` declares macOS only.** Misaki already declares iOS 17;
  nothing in `Sources/` touches a macOS-only API. Adding `.iOS(.v17)` is a
  one-line change, not a port.
- **8 languages is really 1.** 54 voices span en/es/fr/hi/it/ja/pt/zh, but the
  bundled G2P is **English only** and `KPipeline.resolveG2P` throws
  `unsupportedLanguageCode` for everything else. German and Korean have no
  voices at all. Any non-English Studio voice needs its own G2P first — so the
  Big-8 store story cannot ride on this package alone.
- **Weights are 310 MB fp32.** fp16 halves it; int8 would be ~80 MB. Worth
  quantizing before shipping an on-demand download.
- **The CoreML/ANE path is not exercised here** and needs the Python conversion
  scripts run first. `SegmentedCoreMLModel.swift` also carries four
  `switch must be exhaustive` warnings upstream. The MLX path is the safer
  first target; ANE is a battery optimization to evaluate later.
- Voices are ~510 KB each (54 ≈ 27 MB), suitable for on-demand download.

## Files here

| | |
| --- | --- |
| `WordTimings.swift` | Reference implementation of exact word timings. **Not a member of any target** — `Mi Speaks.xcodeproj` uses classic file references, not synced groups, so nothing under `docs/` is compiled. |
| `build-cmudict-supplement.py` | ARPAbet→Kokoro converter + supplement builder. Verified: 126,052 in, 77,126 out, 0 rejected. |
| `oov-audit-pride-and-prejudice.tsv` | Every dropped word with its occurrence count. |

## Background playback: GPU inference is impossible on iPhone

**Metal work from a backgrounded app is prohibited** — the command buffer is
aborted with `kIOGPUCommandBufferCallbackErrorBackgroundExecutionNotPermitted`
("Insufficient Permission (to submit GPU work from background)"), and having
`UIBackgroundModes=[audio]` does not exempt it. iOS 26 added an entitlement,
`com.apple.developer.background-tasks.continued-processing.gpu`, but it is
**iPad M3-or-better only and unsupported on every iPhone** —
`BGTaskScheduler.shared.supportedResources.contains(.gpu)` is false there.

So MLX inference can only run while the app is foreground. **Rendering ahead to
disk is the architecture, not an optimisation**: playback must always be a file
being played, in the foreground too, so that backgrounding changes nothing.
Mi Speaks already proves this shape on watchOS, where each sentence is rendered
to a temp file, played with `AVAudioPlayer`, and the word highlight is replayed
against `AVAudioPlayer.currentTime`.

### The CoreML/ANE path was the hoped-for escape hatch. It is not viable.

The segmented CoreML model runs ALBERT + decoder on the ANE and the two LSTM
stages on CPU — no Metal, so the background restriction should not apply to it.
Tested on the device, pinned to `.cpuAndNeuralEngine`. It fails on its own
merits, before the background question is even reached:

| | |
| --- | --- |
| First load (ANE compile of 4 packages) | **1,896 s — 31.6 minutes** |
| `maxPhonemeCount` | **62** (the MLX path allows **510**) |
| Resident cost | ~2 GB (jetsam headroom 3295 MB → 1288 MB) |
| Stability | died during or just after load on **3 of 3** attempts, including with the compile cached |

**`maxPhonemeCount = 62` is the disqualifying one.** That is roughly ten words
per forward pass, a fixed input shape baked into the conversion rather than
something a flag changes. Every sentence would be synthesized as disconnected
ten-word fragments, putting an audible prosodic seam every few seconds — fatal
for a read-along book app. The 31-minute compile and the 2 GB footprint merely
confirm it.

So there is **no background-capable neural engine on iPhone**. The prepare-ahead
buffer is not a fallback to a second engine; it is the entire design, and has to
be deep enough on its own.

(The compile is cached in `Library/Caches/<bundle>/com.apple.e5rt.e5bundlecache`
and does survive relaunch — the repeat deaths were not recompiles.)

## Next steps, in order

1. **Measure on a physical iPhone** — RTF and battery over a sustained read.
   This is the remaining go/no-go and needs the phone connected.
2. ~~Build the supplement into the app~~ — **done**, see
   `Mi Speaks/Utilities/PhonemeSupplement.swift` and
   `Mi Speaks/Resources/phoneme-supplement.tsv` (19 tests). The `isKnown` →
   annotate wiring lands with the engine, since it needs Misaki.
3. Introduce a `SpeechEngine` protocol behind `SpeakEasy`, keeping
   `AVSpeechSynthesizer` as the fallback **and** as the watch path (the watch
   must render to file and play via `AVAudioPlayer` regardless).
4. Quantize the weights and design the on-demand download.
5. Only then decide on ANE, and on the learned G2P for the last 0.16%.
