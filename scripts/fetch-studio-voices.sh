#!/bin/bash
# Fetch the Studio Voices model + voice packs into the on-demand-resources
# staging folder.
#
# ODR content has to exist at BUILD time — Xcode uploads the asset pack to
# Apple as part of the app — but ~325 MB does not belong in git. So the files
# are fetched here instead, into a gitignored folder, by developers before an
# archive and by Xcode Cloud in ci_post_clone.sh.
#
# Idempotent: a file that is already present with the right SHA-256 is left
# alone, so a rebuild costs nothing.
set -euo pipefail

REPO_ROOT="${CI_PRIMARY_REPOSITORY_PATH:-$(cd "$(dirname "$0")/.." && pwd)}"
DEST="$REPO_ROOT/Resources/StudioVoices"
BASE="${STUDIO_VOICES_BASE_URL:-https://huggingface.co/mweinbach/Kokoro-82M-Swift/resolve/main/MLX_GPU}"

# Pinned digests for the two files that must be exactly right; a truncated
# safetensors fails deep inside MLX with something unhelpful.
WEIGHTS_SHA="e910a0d08651e767910c0ba46cee19f40fc28ce1a774c6f2c4c626fe156c87a6"
CONFIG_SHA="5abb01e2403b072bf03d04fde160443e209d7a0dad49a423be15196b9b43c17f"

VOICES=(
  af_alloy af_aoede af_bella af_heart af_jessica af_kore af_nicole af_nova
  af_river af_sarah af_sky am_adam am_echo am_eric am_fenrir am_liam
  am_michael am_onyx am_puck am_santa bf_alice bf_emma bf_isabella bf_lily
  bm_daniel bm_fable bm_george bm_lewis
)

# Voice-pack digests come from the one place the app pins them, so the pack that
# is uploaded to App Store Connect is byte-identical to what the app verifies.
INSTALLER="$REPO_ROOT/Mi Speaks/Utilities/StudioVoiceInstaller.swift"
voice_sha() {  # voice-id -> pinned digest (empty if not pinned)
  awk -v key="\"$1.npy\":" '$1 == key { getline; gsub(/[",]/, ""); print $1; exit }' "$INSTALLER"
}

mkdir -p "$DEST"

fetch() {  # remote-path  local-name  [expected-sha]
  local remote="$1" name="$2" expected="${3:-}"
  local out="$DEST/$name"
  if [ -f "$out" ] && [ -n "$expected" ]; then
    if [ "$(shasum -a 256 "$out" | cut -d' ' -f1)" = "$expected" ]; then
      echo "  ok (cached)  $name"; return
    fi
    echo "  stale, refetching  $name"; rm -f "$out"
  elif [ -s "$out" ] && [ -z "$expected" ]; then
    echo "  ok (cached)  $name"; return
  fi

  echo "  downloading  $name"
  curl -fSL --proto '=https' --proto-redir '=https' --retry 3 --retry-delay 2 -o "$out.part" "$BASE/$remote"
  if [ -n "$expected" ]; then
    local actual; actual="$(shasum -a 256 "$out.part" | cut -d' ' -f1)"
    if [ "$actual" != "$expected" ]; then
      rm -f "$out.part"
      echo "CHECKSUM MISMATCH for $name" >&2
      echo "  expected $expected" >&2
      echo "  actual   $actual" >&2
      exit 1
    fi
  fi
  mv "$out.part" "$out"
}

echo "=== Studio Voices assets -> $DEST"
fetch "config.json"              "config.json"              "$CONFIG_SHA"
fetch "kokoro-v1_0.safetensors"  "kokoro-v1_0.safetensors"  "$WEIGHTS_SHA"
for voice in "${VOICES[@]}"; do
  pinned="$(voice_sha "$voice")"
  if [ -z "$pinned" ]; then echo "no pinned digest for $voice in $INSTALLER" >&2; exit 1; fi
  fetch "voices/$voice.npy" "$voice.npy" "$pinned"
done

echo "=== done: $(du -sh "$DEST" | cut -f1) in $(ls -1 "$DEST" | wc -l | tr -d ' ') files"
