#!/usr/bin/env bash
#
# Captures Mi Speaks on the iPhone Duo — COVER panel (1398x2034) and INNER panel (2853x2007
# landscape, unfolded) — for the APP_IPHONE_DUO store slot. Mirrors the iPhone leg of
# Tools/capture_screenshots.sh: same gated scenes (-MiSpeaksScreenshotScene), same four light
# scenes + two dark ones, same blank/still-frame guards. The watch and iPad legs are not mirrored.
#
# PRECONDITION: two booted iPhone Duo simulators, one folded (cover live) and one unfolded (inner
# live). The fold cannot be scripted; this script never boots, reboots or shuts a Duo sim down.
# Consequently there is NO system-language reboot step (sim_language in the iPhone rig): locales
# are applied with launch arguments only (-AppleLanguages / -AppleLocale via cap_locale_args), so
# the SpringBoard status-bar date stays in the sim's own language.
#
# Each scene is captured ONLY on the panel DUO_PLAN (.local-screenshots.conf) assigns it. A locale
# directory is a COMPLETE replacement set, so every locale dir gets every scene its panel's plan
# lists (the same scenes as the base set), never just the hero.
#
# The Mac is muted for the capture window (the app talks) and restored on exit.
#
# Output: screenshots/iphone-duo-cover/ and screenshots/iphone-duo-inner/ (+ <locale>/ with CAP_LOCALES).
# CAP_SKIP_CLEAN=1 keeps existing frames (and locale dirs). Usage: ./Tools/capture_duo.sh
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT"
# shellcheck disable=SC1091
source "$PROJECT_ROOT/../../_shared/screenshots/capture-lib.sh"

BUNDLE="com.blaineam.Mi-Speaks"
export CAP_APP_NAME="Mi Speaks"
OUT_DIR="$PROJECT_ROOT/screenshots"
PROJ="Mi Speaks.xcodeproj"

# <nn>|<file>|<scene>|<appearance>  — same scenes/order as capture_screenshots.sh (SCENES + DARK_SCENES).
SCENES=(
    "01|01-editor.png|editor|light"
    "02|02-voices.png|voices|light"
    "03|03-page.png|page|light"
    "04|04-chapters.png|chapters|light"
    "05|05-dark-editor.png|editor|dark"
    "06|06-dark-voices.png|voices|dark"
)

# --- Audio: mute for the capture window, restore the exact previous state (also on abnormal exit).
SAVED_MUTED=""
mute_on() {
    [ -n "$SAVED_MUTED" ] && return 0
    SAVED_MUTED="$(osascript -e 'output muted of (get volume settings)')"
    osascript -e 'set volume output muted true'
}
mute_off() {
    [ -z "$SAVED_MUTED" ] && return 0
    osascript -e "set volume output muted $SAVED_MUTED" || true
    SAVED_MUTED=""
}
on_exit() { local rc=$?; mute_off; exit "$rc"; }
trap on_exit EXIT

# Panel for each scene, from DUO_PLAN.
# shellcheck disable=SC1091
source "$PROJECT_ROOT/.local-screenshots.conf"
plan_posture() { local e; for e in "${DUO_PLAN[@]}"; do [ "${e%%:*}" = "$1" ] && { echo "${e##*:}"; return; }; done; }

# A blank frame (the white launch placeholder) must never ship: body below the status bar is one flat colour.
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

# Wait until the app has painted something (cold first launch can draw nothing for a while).
warm_up() { # <posture>
    local udid; udid="$(cap_duo_udid "$1")"
    xcrun simctl launch "$udid" "$BUNDLE" >/dev/null 2>&1 || true
    local warm="${TMPDIR:-/tmp}/.mispeaks-duo-warm-$$.png" waited=0
    while [ "$waited" -lt 90 ]; do
        sleep 5; waited=$((waited + 5))
        xcrun simctl io "$udid" screenshot "$warm" >/dev/null 2>&1 || continue
        blank_frame "$warm" || break
    done
    rm -f "$warm"
    echo "  ($1 warm-up: ${waited}s)"
}

appearance() { xcrun simctl ui "$1" appearance "$2" >/dev/null 2>&1 || true; sleep 1; }

# shoot <posture> <scene> <appearance> <dest> <label> [launch args…] — launch, settle (the Studio warm-up
# spinner and the picker sheet need time), capture the panel, reject blank frames, retry once.
shoot() {
    local posture="$1" scene="$2" look="$3" dest="$4" label="$5"; shift 5
    local udid attempt; udid="$(cap_duo_udid "$posture")"
    appearance "$udid" "$look"
    for attempt in 1 2; do
        xcrun simctl terminate "$udid" "$BUNDLE" >/dev/null 2>&1 || true; sleep 1
        cap_terminate_foreign "$udid" "$BUNDLE"
        xcrun simctl launch "$udid" "$BUNDLE" -MiSpeaksScreenshotScene "$scene" "$@" >/dev/null 2>&1
        cap_duo_shot "$posture" "$dest" $((12 + (attempt - 1) * 8)) || return 1
        if blank_frame "$dest"; then
            echo "  … $label blank, retrying" >&2
            continue
        fi
        appearance "$udid" light
        echo "  ✓ $label"
        return 0
    done
    echo "  ✗ $label — blank frame twice; the app drew nothing" >&2
    return 1
}

mute_on
# Persistent DerivedData (not /tmp). Mi Speaks embeds a watch app, so no forced -sdk iphonesimulator ("none").
cap_duo_prepare "$PROJ" "Mi Speaks" "$BUNDLE" \
    "$HOME/Library/Developer/Xcode/DerivedData/mispeaks-shots-duo" none
for POSTURE in cover inner; do warm_up "$POSTURE"; done

# CAP_SKIP_CLEAN=1 keeps the existing frames (an English-only recapture over the other languages' sets).
for POSTURE in cover inner; do
    [ "${CAP_SKIP_CLEAN:-0}" = 1 ] || rm -rf "$OUT_DIR/iphone-duo-$POSTURE"
    mkdir -p "$OUT_DIR/iphone-duo-$POSTURE"
done

capture_locale() {  # capture_locale <locale, or "" for the English base>
    local locale="$1" entry nn file scene look posture dir args=""
    [ -n "$locale" ] && args="$(cap_locale_args "$locale")"
    echo "  — ${locale:-en-US}"
    for entry in "${SCENES[@]}"; do
        IFS='|' read -r nn file scene look <<<"$entry"
        posture="$(plan_posture "$nn")"
        [ -n "$posture" ] || { echo "  ✗ $file is not in DUO_PLAN" >&2; return 1; }
        dir="$OUT_DIR/iphone-duo-$posture"; [ -n "$locale" ] && dir="$dir/$locale"; mkdir -p "$dir"
        # shellcheck disable=SC2086
        shoot "$posture" "$scene" "$look" "$dir/$file" "$posture ${locale:+$locale/}${file%.png}" $args
    done
}

capture_locale ""
for LOCALE in $(cap_locales); do capture_locale "$LOCALE"; done
for POSTURE in cover inner; do
    xcrun simctl terminate "$(cap_duo_udid "$POSTURE")" "$BUNDLE" >/dev/null 2>&1 || true
done
echo "✓ Duo captures: $OUT_DIR/iphone-duo-{cover,inner}"
