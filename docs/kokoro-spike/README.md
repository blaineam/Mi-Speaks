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

**Not yet measured: the iPhone.** No physical device was connected when this ran
(the "iPhone 17 Pro Max" in `devicectl list devices` is a simulator, and an MLX
number from the simulator is the Mac's GPU, so it would be meaningless). The
whole stack *does* compile for `arm64-apple-ios` — Kokoro, Misaki, MLX, MLXNN,
Cmlx (the C++/Metal core) and swift-numerics all produce device objects. Expect
an iPhone RTF materially worse than 0.08 but still far under 1; that has to be
confirmed on hardware before committing, along with a battery measurement over
a sustained read.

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
inventory. **All 126,052 entries convert with zero vocab violations**, and it
ships only what Misaki lacks: **77,126 entries, 1.8 MB raw / 0.5 MB gzipped.**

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

## Next steps, in order

1. **Measure on a physical iPhone** — RTF and battery over a sustained read.
   This is the remaining go/no-go and needs the phone connected.
2. Build the supplement into the app and wire the `isKnown` → annotate pass.
3. Introduce a `SpeechEngine` protocol behind `SpeakEasy`, keeping
   `AVSpeechSynthesizer` as the fallback **and** as the watch path (the watch
   must render to file and play via `AVAudioPlayer` regardless).
4. Quantize the weights and design the on-demand download.
5. Only then decide on ANE, and on the learned G2P for the last 0.16%.
