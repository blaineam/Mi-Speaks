#!/usr/bin/env bash
# Mi Speaks App Store screenshots (iPhone + iPad + Apple Watch).
#
# Phone/iPad: the gated screenshot flow (ScreenshotMode.swift) stages a
# fictional document and opens the surface being captured —
#   -MiSpeaksScreenshotScene editor|voices|page|chapters
# editor   sample copy in the editor, with a Studio voice selected
# voices   the picker, open on the Studio Voices section
# page     the demo book on its own page with the spoken word highlighted
# chapters the detected chapter list over the page view
# Premium is staged too, simulator-only, so the Studio surfaces are reachable;
# the Studio engine itself is the simulator stand-in (StudioVoiceStub.swift),
# because MLX cannot create a Metal device here.
# Frame with docs/appstore-screenshots/MiSpeaks-{iphone,ipad}.monkr (Monkr CLI).
#
# Watch: the watch app's gated scenes (-MiSpeaksScreenshotScene player|list,
# see WatchScreenshotMode in WatchSpeechStore.swift) render a fictional demo
# library — player mid-read with the live word highlight, then the speech
# list. Captured on an Apple Watch Series 11 46mm simulator (native 416x496 —
# exactly the ASC APP_WATCH_SERIES_10 size).
#
# Everything lands in screenshots/<rawKey>/, which is the directory the shared
# update-screenshots.sh pipeline reads (rawKeys in .local-screenshots.conf).
# This used to write the phone and iPad shots under docs/appstore-screenshots/
# instead, and they only reached the pipeline because somebody copied them
# across by hand.
#
# Usage: ./Tools/capture_screenshots.sh [all|iphone|ipad|watch]
set -uo pipefail
cd "$(dirname "$0")/.."

# Shared capture helpers — status-bar hygiene (these sims are shared with ~20
# other apps; a leftover app stamps a "back to <App>" breadcrumb on us).
source "$(cd "$(dirname "$0")/../../../_shared/screenshots" && pwd)/capture-lib.sh"

BUNDLE=com.blaineam.Mi-Speaks
WATCH_BUNDLE=com.blaineam.Mi-Speaks.watchkitapp
IPHONE="${IPHONE_SIM:-iPhone 17 Pro Max}"
IPAD="${IPAD_SIM:-iPad Pro 13-inch (M5)}"
WATCH="${WATCH_SIM:-Apple Watch Series 11 (46mm)}"
SHOTS=screenshots
DD=/tmp/mispeaks-shots-dd-ios
WATCH_DD=/tmp/mispeaks-shots-dd-watch
PROJ=$(find . -name "*.xcodeproj" -maxdepth 3 | head -1)
ONLY="${1:-all}"

# ── Audio: simulators play app audio out loud (this app literally talks).
#    Mute the Mac for the capture windows only (builds stay unmuted) and
#    restore the exact previous mute state afterwards — including on abnormal
#    exit (trap).
SAVED_MUTED=""
MUTE_STARTED_AT=0
mute_on() {
  [ -n "$SAVED_MUTED" ] && return 0
  SAVED_MUTED="$(osascript -e 'output muted of (get volume settings)')"
  osascript -e 'set volume output muted true'
  MUTE_STARTED_AT=$(date +%s)
}
mute_off() {
  [ -z "$SAVED_MUTED" ] && return 0
  osascript -e "set volume output muted $SAVED_MUTED" || true
  echo "  (muted window: $(( $(date +%s) - MUTE_STARTED_AT ))s)"
  SAVED_MUTED=""
}
trap mute_off EXIT

# The scenes captured on phone and iPad, in listing order.
SCENES=("editor|01-editor.png" "voices|02-voices.png" "page|03-page.png" "chapters|04-chapters.png")

# A blank frame is this rig's worst failure mode: the app launches, draws
# nothing but its white launch placeholder, and the result still looks like a
# screenshot — during the 2.0 capture a cold-booted simulator produced four of
# them and they would have shipped. Reject anything whose body below the status
# bar is essentially one flat colour.
blank_frame() { # <png> -> 0 blank, 1 has content
  python3 - "$1" <<'BLANKCHECK'
import sys
from PIL import Image, ImageStat
image = Image.open(sys.argv[1]).convert("L")
width, height = image.size
body = image.crop((0, int(height * 0.12), width, height))
sys.exit(0 if ImageStat.Stat(body).stddev[0] < 4.0 else 1)
BLANKCHECK
}

# Launch one scene and capture it. simctl's screenshot service can't write into
# ~/Documents (no TCC grant) — capture to TMPDIR and mv from this shell; fail
# loudly rather than leave a stale frame in place.
shoot() { # <udid> <scene> <destination png> <label> [extra launch args…]
  local udid="$1" scene="$2" dest="$3" label="$4"; shift 4
  local tmp="${TMPDIR:-/tmp}/.mispeaks-shot-$$.png"
  local attempt
  for attempt in 1 2; do
    xcrun simctl terminate "$udid" "$BUNDLE" 2>/dev/null; sleep 1
    xcrun simctl launch "$udid" "$BUNDLE" -MiSpeaksScreenshotScene "$scene" "$@" >/dev/null 2>&1
    # The PDF scenes draw a document, import it and stage the reader mid-word;
    # the voices scene waits on the picker sheet. 9s covers all of them, and a
    # second attempt gets 6s more for a simulator that is still waking up.
    sleep $((9 + (attempt - 1) * 6))
    xcrun simctl io "$udid" screenshot "$tmp" 2>/dev/null \
      || { echo "  ✗ $label — simctl screenshot failed" >&2; exit 1; }
    if blank_frame "$tmp"; then
      echo "  … $label blank, retrying" >&2
      continue
    fi
    mv -f "$tmp" "$dest"
    echo "  ✓ $label"
    return 0
  done
  echo "  ✗ $label — blank frame twice; the app drew nothing" >&2
  exit 1
}

cap() { # <sim> <rawKey>
  local udid; udid=$(xcrun simctl list devices available | grep -F "$1 (" | head -1 | grep -oE '[0-9A-F-]{36}')
  [ -z "$udid" ] && { echo "  ✗ no sim: $1"; return; }
  mute_on
  xcrun simctl boot "$udid" 2>/dev/null; xcrun simctl bootstatus "$udid" -b >/dev/null 2>&1
  cap_clean_statusbar "$udid"
  xcrun simctl install "$udid" "$APP"
  mkdir -p "$SHOTS/$2"

  # Warm-up launch, the same one the watch flow already needs — but WAITED ON
  # rather than slept through. On a cold-booted simulator the first launch
  # after an install can draw nothing for the better part of a minute (the
  # iPad Pro sim was the worst), and a fixed sleep either wastes time or lands
  # the capture on the white launch placeholder. Poll until the app has
  # actually painted something.
  xcrun simctl launch "$udid" "$BUNDLE" >/dev/null 2>&1
  local warm="${TMPDIR:-/tmp}/.mispeaks-warm-$$.png"
  local waited=0
  while [ "$waited" -lt 90 ]; do
    sleep 5; waited=$((waited + 5))
    xcrun simctl io "$udid" screenshot "$warm" >/dev/null 2>&1 || continue
    blank_frame "$warm" || break
  done
  rm -f "$warm"
  echo "  (warm-up: ${waited}s)"

  local scene file
  for entry in "${SCENES[@]}"; do
    scene="${entry%%|*}"; file="${entry#*|}"
    shoot "$udid" "$scene" "$SHOTS/$2/$file" "$2 ${file%.png}"
  done
  # Only the hero needs the status-bar check; it is the one with the app's own
  # chrome at the top, and a leftover "back to <App>" breadcrumb shows there.
  cap_verify_statusbar "$SHOTS/$2/01-editor.png" \
    || { echo "  ✗ $2 01-editor rejected — status bar leak" >&2; exit 1; }

  # Localized hero captures (CAP_LOCALES=big8) → <rawKey>/<locale>/
  if [ -n "$(cap_locales)" ]; then
    for LOCALE in $(cap_locales); do
      echo "  — locale $LOCALE"
      mkdir -p "$SHOTS/$2/$LOCALE"
      # shellcheck disable=SC2046
      shoot "$udid" editor "$SHOTS/$2/$LOCALE/01-editor.png" "$2 $LOCALE/01-editor" \
        $(cap_locale_args "$LOCALE")
    done
  fi
  xcrun simctl terminate "$udid" "$BUNDLE" 2>/dev/null
  mute_off
}

cap_watch() {
  local udid; udid=$(xcrun simctl list devices available | grep -F "$WATCH (" | head -1 | grep -oE '[0-9A-F-]{36}')
  [ -z "$udid" ] && { echo "  ✗ no sim: $WATCH"; return; }
  echo "• Building watch app…"
  xcodebuild -project "$PROJ" -scheme "Mi Speaks Watch" \
    -destination "platform=watchOS Simulator,id=$udid" -configuration Debug \
    -derivedDataPath "$WATCH_DD" CODE_SIGNING_ALLOWED=NO build >/dev/null
  local app
  app=$(find "$WATCH_DD/Build/Products/Debug-watchsimulator" -maxdepth 1 -name "*.app" | head -1)
  [ -z "$app" ] && { echo "  ✗ no watch .app built"; return; }
  mute_on
  xcrun simctl boot "$udid" 2>/dev/null; xcrun simctl bootstatus "$udid" -b >/dev/null 2>&1
  xcrun simctl terminate "$udid" "$WATCH_BUNDLE" 2>/dev/null
  xcrun simctl uninstall "$udid" "$WATCH_BUNDLE" 2>/dev/null
  xcrun simctl install "$udid" "$app"
  mkdir -p "$SHOTS/watch-46mm"
  # Warm-up: first post-install launch can lose the launch-arg routing race.
  xcrun simctl launch "$udid" "$WATCH_BUNDLE" >/dev/null 2>&1
  sleep 3
  local scene file
  for entry in "player|01-player.png" "list|02-list.png"; do
    scene="${entry%%|*}"; file="${entry#*|}"
    xcrun simctl terminate "$udid" "$WATCH_BUNDLE" 2>/dev/null
    xcrun simctl launch "$udid" "$WATCH_BUNDLE" -MiSpeaksScreenshotScene "$scene" >/dev/null 2>&1
    sleep 4
    tmp="${TMPDIR:-/tmp}/.mispeaks-watch-$$.png"
    xcrun simctl io "$udid" screenshot "$tmp" 2>/dev/null \
      && mv -f "$tmp" "$SHOTS/watch-46mm/$file" && echo "  ✓ watch-46mm/$file" \
      || echo "  ✗ watch-46mm/$file — simctl screenshot failed" >&2
  done
  xcrun simctl terminate "$udid" "$WATCH_BUNDLE" 2>/dev/null
  mute_off
}

if [ "$ONLY" = "all" ] || [ "$ONLY" = "iphone" ] || [ "$ONLY" = "ipad" ]; then
  echo "• Building…"
  xcodebuild -project "$PROJ" -scheme "Mi Speaks" -destination "generic/platform=iOS Simulator" \
    -configuration Debug -derivedDataPath "$DD" -allowProvisioningUpdates CODE_SIGNING_ALLOWED=NO build >/dev/null
  APP="$DD/Build/Products/Debug-iphonesimulator/Mi Speaks.app"
  { [ "$ONLY" = "all" ] || [ "$ONLY" = "iphone" ]; } && cap "$IPHONE" iphone-6.9
  { [ "$ONLY" = "all" ] || [ "$ONLY" = "ipad" ]; } && cap "$IPAD" ipad-13
fi

if [ "$ONLY" = "all" ] || [ "$ONLY" = "watch" ]; then
  cap_watch
fi

echo "• Frame: ../_shared/update-screenshots.sh --skip-capture --no-upload (uses .local-screenshots.conf)"
