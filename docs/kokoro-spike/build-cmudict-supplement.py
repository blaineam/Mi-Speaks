#!/usr/bin/env python3
"""Build the CMUdict phoneme supplement that Kokoro's bundled lexicon is missing.

Misaki (the G2P bundled with kokoro-swift) has no out-of-vocabulary fallback at
all: `Lexicon.callAsFunction` returns nil for any word it does not know, and
the pipeline passes `unk: ""`, so the word is DELETED from the phoneme string
and never spoken. Measured on Pride and Prejudice that is 2.03% of all words —
and it is overwhelmingly the proper nouns, so "Mr. Darcy" reads as "Mr.".

CMUdict is BSD-2-clause, has ~126k entries including most English names, and
every single entry converts into Kokoro's phoneme vocabulary without loss.
Adding it takes the drop rate from 2.03% to 0.44%.

Output: a sorted TSV, "word\tphonemes" per line — the WHOLE convertible
dictionary, ~126k entries, 2.6 MB raw / 0.8 MB gzipped. TSV rather than JSON because
it is ~300 KB smaller and parses several times faster than JSONSerialization
for a flat string map, which matters when it is loaded on a phone.

Usage:
    python3 build-cmudict-supplement.py \
        --misaki-resources path/to/Misaki/Sources/Misaki/Resources \
        --output "Mi Speaks/Resources/phoneme-supplement.tsv"
"""

import argparse
import gzip
import json
import os
import re
import urllib.request

CMUDICT_URL = "https://raw.githubusercontent.com/cmusphinx/cmudict/master/cmudict.dict"

# Kokoro's US phoneme inventory. Note it writes the five English diphthongs as
# SINGLE characters (A=eɪ, I=aɪ, O=oʊ, W=aʊ, Y=ɔɪ) — a textbook IPA table
# produces out-of-vocab phonemes that the model silently mis-tokenizes.
US_VOCAB = set("AIOWYbdfhijklmnpstuvwzæðŋɑɔəɛɜɡɪɹɾʃʊʌʒʤʧˈˌθᵊᵻʔ")

ARPA_TO_KOKORO = {
    "AA": "ɑ", "AE": "æ", "AH": "ʌ", "AO": "ɔ", "AW": "W", "AY": "I",
    "B": "b", "CH": "ʧ", "D": "d", "DH": "ð", "EH": "ɛ", "ER": "ɜɹ",
    "EY": "A", "F": "f", "G": "ɡ", "HH": "h", "IH": "ɪ", "IY": "i",
    "JH": "ʤ", "K": "k", "L": "l", "M": "m", "N": "n", "NG": "ŋ",
    "OW": "O", "OY": "Y", "P": "p", "R": "ɹ", "S": "s", "SH": "ʃ",
    "T": "t", "TH": "θ", "UH": "ʊ", "UW": "u", "V": "v", "W": "w",
    "Y": "j", "Z": "z", "ZH": "ʒ",
}


def convert(arpa_tokens):
    """ARPAbet (with 0/1/2 stress digits) -> Kokoro phonemes, or None."""
    out = []
    for token in arpa_tokens:
        stress = ""
        base = token
        if token and token[-1].isdigit():
            base, digit = token[:-1], token[-1]
            stress = "ˈ" if digit == "1" else ("ˌ" if digit == "2" else "")
        # Unstressed AH is a schwa and unstressed ER is a schwa-r; taking the
        # stressed mapping for these is the single biggest source of a
        # "robotic, over-enunciated" result.
        if base == "AH" and not stress:
            phoneme = "ə"
        elif base == "ER" and not stress:
            phoneme = "əɹ"
        else:
            phoneme = ARPA_TO_KOKORO.get(base)
        if phoneme is None:
            return None
        out.append(stress + phoneme)
    return "".join(out)


def load_misaki(resources):
    known = set()
    for name in ("us_gold.json", "us_silver.json"):
        with open(os.path.join(resources, name), encoding="utf-8") as handle:
            for key, value in json.load(handle).items():
                if value is not None:
                    known.add(key)
    return known


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--misaki-resources", required=True)
    parser.add_argument("--output", default="phoneme-supplement.tsv")
    parser.add_argument("--cmudict", help="local cmudict.dict (downloaded if omitted)")
    args = parser.parse_args()

    if args.cmudict:
        raw = open(args.cmudict, encoding="utf-8").read()
    else:
        print(f"downloading {CMUDICT_URL}")
        raw = urllib.request.urlopen(CMUDICT_URL).read().decode("utf-8")

    entries = {}
    for line in raw.splitlines():
        line = line.split("#")[0].strip()
        if not line:
            continue
        parts = line.split()
        # "darcy(2)" is an alternate pronunciation; keep the first only.
        word = re.sub(r"\(\d+\)$", "", parts[0])
        entries.setdefault(word, parts[1:])

    known = load_misaki(args.misaki_resources)

    def misaki_has(word):
        return any(
            variant in known
            for variant in (word, word.lower(), word[:1].upper() + word[1:].lower())
        )

    # Ship the WHOLE dictionary, not just what Misaki lacks.
    #
    # The obvious optimisation — drop the ~49k words Misaki already knows — was
    # tried and reverted. The derivation layers resolve a word by looking its
    # PARTS up in this file, and the parts are usually ordinary words that
    # Misaki does know: "Netherfield" needs "nether" + "field", "Bennets" needs
    # "Bennet". Excluding them left those layers unable to resolve anything and
    # broke the exact cases they exist for. The extra ~1 MB is a rounding error
    # next to the voice model, and duplicate entries are never consulted for a
    # word the engine already handled, because the caller only ever asks about
    # words its own G2P failed on.
    supplement, rejected, already_known = {}, 0, 0
    for word, arpa in entries.items():
        phonemes = convert(arpa)
        if phonemes is None or set(phonemes) - US_VOCAB:
            rejected += 1
            continue
        if misaki_has(word):
            already_known += 1
        supplement[word] = phonemes

    with open(args.output, "w", encoding="utf-8") as handle:
        for word in sorted(supplement):
            # Sorted so the file diffs cleanly when CMUdict is refreshed.
            handle.write(f"{word}\t{supplement[word]}\n")

    size = os.path.getsize(args.output)
    packed = len(gzip.compress(open(args.output, "rb").read(), 9))
    print(
        f"{len(entries)} cmudict entries, {len(supplement)} shipped "
        f"({len(supplement) - already_known} that Misaki lacks), {rejected} rejected"
    )
    print(f"{args.output}: {size / 1048576:.1f} MB raw, {packed / 1048576:.1f} MB gzipped")


if __name__ == "__main__":
    main()
