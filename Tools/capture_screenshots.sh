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
# Overridable, so a capture doesn't have to share a build folder with another
# build or test run that is using the default one.
DD="${SHOTS_DD:-/tmp/mispeaks-shots-dd-ios}"
WATCH_DD="${SHOTS_WATCH_DD:-/tmp/mispeaks-shots-dd-watch}"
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
# The EXIT trap must not swallow the script's status. mute_off ends in an
# assignment (status 0), and that became the script's exit code — a run that
# aborted on a rejected frame still reported success, and five locales were
# silently missing. Capture the real status first and re-exit with it.
on_exit() { local rc=$?; mute_off; exit "$rc"; }
trap on_exit EXIT

# The scenes captured on phone and iPad, in listing order.
SCENES=("editor|01-editor.png" "voices|02-voices.png" "page|03-page.png" "chapters|04-chapters.png")

# The same app at night. Someone listening to a chapter in bed is the case the
# app is for, and every shot on the listing was a white screen — the reader
# especially, which is a white page whatever the system is set to. The dark
# shots are the editor and the voice picker, which are the app's own chrome
# and change with the setting.
DARK_SCENES=("editor|05-dark-editor.png" "voices|06-dark-voices.png")

appearance() { # <udid> <light|dark>
  xcrun simctl ui "$1" appearance "$2" >/dev/null 2>&1 || true
  sleep 1
}

# cap_verify_statusbar shells out to a Swift guard (a cached binary, or the
# swift interpreter when that binary is missing). A non-zero return for ANY
# reason is read as "status bar leak", and one transient failure aborted a
# whole run over a frame that re-checks clean. The guard is a deterministic
# read of a static PNG, so retrying costs nothing and a REAL leak still fails
# both times — this filters tool flakiness, not leaks.
verify_statusbar_strict() { # <png> <label>
  local png="$1" label="$2"
  cap_verify_statusbar "$png" && return 0
  echo "  … $label status-bar check failed, re-checking" >&2
  sleep 1
  cap_verify_statusbar "$png" && { echo "  ✓ $label status bar clean on re-check" >&2; return 0; }
  echo "  ✗ $label rejected — status bar leak (confirmed twice)" >&2
  return 1
}

# The watch scenes, in listing order (see WatchScreenshotMode).
WATCH_SCENES=("player|01-player.png" "list|02-list.png")

# watch_shoot <udid> <scene> <dest png> <label> [extra launch args…]
# The watch equivalent of shoot(). Kept separate: watchOS needs no status-bar
# override and no blank-frame retry loop, and a failure here is reported rather
# than fatal, which is how the watch flow already behaved.
watch_shoot() {
  local udid="$1" scene="$2" dest="$3" label="$4"; shift 4
  local tmp="${TMPDIR:-/tmp}/.mispeaks-watch-$$.png"
  mkdir -p "$(dirname "$dest")"
  xcrun simctl terminate "$udid" "$WATCH_BUNDLE" 2>/dev/null
  xcrun simctl launch "$udid" "$WATCH_BUNDLE" -MiSpeaksScreenshotScene "$scene" "$@" >/dev/null 2>&1
  sleep 4
  if xcrun simctl io "$udid" screenshot "$tmp" 2>/dev/null; then
    mv -f "$tmp" "$dest"; echo "  ✓ $label"
  else
    echo "  ✗ $label — simctl screenshot failed" >&2
  fi
}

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

# Two frames with identical pixels -> 0. simctl screenshots are lossless, so
# a settled screen differs by nothing; the threshold stays LOW because the
# warm-up spinner is light grey on white — at a 24-level threshold the iPad's
# spinner passed as "still" and shipped in four frames.
same_frame() { # <png> <png>
  python3 - "$1" "$2" <<'SAMECHECK'
import sys
from PIL import Image, ImageChops
a = Image.open(sys.argv[1]).convert("RGB"); b = Image.open(sys.argv[2]).convert("RGB")
if a.size != b.size: sys.exit(1)
box = ImageChops.difference(a, b).convert("L").point(lambda v: 255 if v > 3 else 0).getbbox()
if box is None: sys.exit(0)
sys.exit(0 if (box[2] - box[0]) * (box[3] - box[1]) < 64 else 1)
SAMECHECK
}

# Partial retakes: SHOT_SCENES="01-editor 02-voices" re-shoots only those iPhone/iPad
# scenes (file stem, e.g. 01-editor). Default (unset) = every scene. Frames not named stay on disk.
shot_wanted() { # <file.png>
  [ -z "${SHOT_SCENES:-}" ] && return 0
  case " $SHOT_SCENES " in *" ${1%.png} "*) return 0 ;; *) return 1 ;; esac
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
    # Wait for a STILL frame. On a loaded Mac the Studio warm-up spinner
    # ("Preparing the Studio voice…") outlived the fixed sleep, and a Dynamic
    # Island was caught mid-animation — both look like real screenshots. A
    # spinner or an animation never produces two identical frames 2.3s apart (not a whole number of seconds: the system spinner turns once a second);
    # a settled screen always does (the status bar is pinned).
    local still=0 n
    for n in 1 2 3 4 5 6 7 8 9 10; do
      sleep 2.3
      xcrun simctl io "$udid" screenshot "$tmp.next.png" 2>/dev/null \
        || { echo "  ✗ $label — simctl screenshot failed" >&2; exit 1; }
      if same_frame "$tmp" "$tmp.next.png"; then still=1; break; fi
      mv -f "$tmp.next.png" "$tmp"
    done
    rm -f "$tmp.next.png"
    [ "$still" = 1 ] || { echo "  … $label never settled, retrying" >&2; continue; }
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

# Set the SIMULATOR's system language, not just the app's. The -AppleLanguages
# launch argument localizes the app, but the status bar belongs to SpringBoard:
# the iPad's status-bar date read "Wed Sep 16" in every locale's listing. The
# global preference only reaches SpringBoard on a boot, so reboot and wait for
# the app to paint again. <udid> <asc-locale|en-US>
sim_language() {
  local udid="$1" l="$2" lang locale
  case "$l" in
    en-US)   lang="en";      locale="en_US" ;;
    zh-Hans) lang="zh-Hans"; locale="zh_CN" ;;
    pt-BR)   lang="pt-BR";   locale="pt_BR" ;;
    it)      lang="it";      locale="it_IT" ;;
    ja)      lang="ja";      locale="ja_JP" ;;
    ko)      lang="ko";      locale="ko_KR" ;;
    *)       lang="${l%%-*}"; locale="${l//-/_}" ;;
  esac
  xcrun simctl spawn "$udid" defaults write -g AppleLanguages -array "$lang"
  xcrun simctl spawn "$udid" defaults write -g AppleLocale -string "$locale"
  xcrun simctl shutdown "$udid" >/dev/null 2>&1
  xcrun simctl boot "$udid" 2>/dev/null; xcrun simctl bootstatus "$udid" -b >/dev/null 2>&1
  # The reboot can lose the "back to light" that followed the previous
  # locale's dark scenes: iPad pt-BR came up dark and shot its light scenes
  # in dark mode. Set it explicitly every time.
  appearance "$udid" light
  cap_clean_statusbar "$udid" "$BUNDLE"
  warm_up "$udid"
}

# Warm-up launch, WAITED ON rather than slept through. On a cold-booted
# simulator the first launch after an install or boot can draw nothing for the
# better part of a minute (the iPad Pro sim was the worst), and a fixed sleep
# either wastes time or lands the capture on the white launch placeholder.
# Poll until the app has actually painted something.
warm_up() { # <udid>
  xcrun simctl launch "$1" "$BUNDLE" >/dev/null 2>&1
  local warm="${TMPDIR:-/tmp}/.mispeaks-warm-$$.png"
  local waited=0
  while [ "$waited" -lt 90 ]; do
    sleep 5; waited=$((waited + 5))
    xcrun simctl io "$1" screenshot "$warm" >/dev/null 2>&1 || continue
    blank_frame "$warm" || break
  done
  rm -f "$warm"
  echo "  (warm-up: ${waited}s)"
}

cap() { # <sim> <rawKey>
  local udid; udid=$(xcrun simctl list devices available | grep -F "$1 (" | head -1 | grep -oE '[0-9A-F-]{36}')
  [ -z "$udid" ] && { echo "  ✗ no sim: $1"; return; }
  mute_on
  xcrun simctl boot "$udid" 2>/dev/null; xcrun simctl bootstatus "$udid" -b >/dev/null 2>&1
  cap_clean_statusbar "$udid"
  xcrun simctl install "$udid" "$APP"
  mkdir -p "$SHOTS/$2"

  sim_language "$udid" en-US

  local scene file
  for entry in "${SCENES[@]}"; do
    scene="${entry%%|*}"; file="${entry#*|}"
    shot_wanted "$file" || continue
    shoot "$udid" "$scene" "$SHOTS/$2/$file" "$2 ${file%.png}"
  done

  appearance "$udid" dark
  for entry in "${DARK_SCENES[@]}"; do
    scene="${entry%%|*}"; file="${entry#*|}"
    shot_wanted "$file" || continue
    shoot "$udid" "$scene" "$SHOTS/$2/$file" "$2 ${file%.png}"
  done
  appearance "$udid" light
  # Only the hero needs the status-bar check; it is the one with the app's own
  # chrome at the top, and a leftover "back to <App>" breadcrumb shows there.
  [ -f "$SHOTS/$2/01-editor.png" ] && shot_wanted 01-editor && { verify_statusbar_strict "$SHOTS/$2/01-editor.png" "$2 01-editor" || exit 1; }

  # Localized captures (CAP_LOCALES=big8) → <rawKey>/<locale>/
  #
  # ALL FOUR scenes, not just the hero: update-screenshots.sh renders each
  # <rawKey>/<locale>/ directory on its own and hands it to asc-screenshots.mjs,
  # which DELETES the locale's existing screenshots before uploading what it
  # was given. A hero-only locale directory therefore does not add a localized
  # hero to a set of four — it replaces that locale's whole set with one image.
  if [ -n "$(cap_locales)" ]; then
    for LOCALE in $(cap_locales); do
      echo "  — locale $LOCALE"
      sim_language "$udid" "$LOCALE"
      mkdir -p "$SHOTS/$2/$LOCALE"
      for entry in "${SCENES[@]}"; do
        scene="${entry%%|*}"; file="${entry#*|}"
    shot_wanted "$file" || continue
        # shellcheck disable=SC2046
        shoot "$udid" "$scene" "$SHOTS/$2/$LOCALE/$file" "$2 $LOCALE/${file%.png}" \
          $(cap_locale_args "$LOCALE")
      done
      appearance "$udid" dark
      for entry in "${DARK_SCENES[@]}"; do
        scene="${entry%%|*}"; file="${entry#*|}"
    shot_wanted "$file" || continue
        # shellcheck disable=SC2046
        shoot "$udid" "$scene" "$SHOTS/$2/$LOCALE/$file" "$2 $LOCALE/${file%.png}" \
          $(cap_locale_args "$LOCALE")
      done
      appearance "$udid" light
      shot_wanted 01-editor && { verify_statusbar_strict "$SHOTS/$2/$LOCALE/01-editor.png" "$2 $LOCALE/01-editor" || exit 1; }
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
  for entry in "${WATCH_SCENES[@]}"; do
    watch_shoot "$udid" "${entry%%|*}" "$SHOTS/watch-46mm/${entry#*|}" "watch-46mm/${entry#*|}"
  done

  # Localized watch captures (CAP_LOCALES) → watch-46mm/<locale>/
  #
  # GUARDED: the watch app is a separate bundle and carries its own
  # localizations. If it has no .lproj, every locale renders the SAME English
  # screen — and because update-screenshots.sh uploads a locale directory as
  # that locale's COMPLETE set (asc-screenshots.mjs deletes first), writing
  # those would replace 8 locales' watch sets with duplicate English frames.
  # Pointless ASC churn that LOOKS localized. Skip loudly instead: the base
  # watch shots already reach every locale via the un-suffixed upload.
  if [ -n "$(cap_locales)" ]; then
    if [ "$(find "$app" -maxdepth 2 -name "*.lproj" | wc -l | tr -d ' ')" -eq 0 ]; then
      echo "  ⚠ watch app has no .lproj — skipping localized watch captures" >&2
      echo "    (localize the Mi Speaks Watch target first; English shots in a" >&2
      echo "     locale dir would overwrite that locale's whole watch set)" >&2
    else
      for LOCALE in $(cap_locales); do
        echo "  — locale $LOCALE"
        mkdir -p "$SHOTS/watch-46mm/$LOCALE"
        for entry in "${WATCH_SCENES[@]}"; do
          # shellcheck disable=SC2046
          watch_shoot "$udid" "${entry%%|*}" "$SHOTS/watch-46mm/$LOCALE/${entry#*|}" \
            "watch-46mm $LOCALE/${entry#*|}" $(cap_locale_args "$LOCALE")
        done
      done
    fi
  fi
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
