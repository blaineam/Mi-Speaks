#!/usr/bin/env bash
# Mi Speaks App Store screenshots (iPhone + iPad).
# Screenshot mode (SpeakEasy.init, gated by -MiSpeaksScreenshotMode) loads
# fictional sample copy into the editor instead of the user's saved text.
# Frame with docs/appstore-screenshots/MiSpeaks-{iphone,ipad}.monkr (Monkr CLI).
set -uo pipefail
cd "$(dirname "$0")/.."
BUNDLE=com.blaineam.Mi-Speaks
IPHONE="${IPHONE_SIM:-iPhone 17 Pro Max}"
IPAD="${IPAD_SIM:-iPad Pro 13-inch (M5)}"
DD=.build-ios-shots
PROJ=$(find . -name "*.xcodeproj" -maxdepth 3 | head -1)

echo "• Building…"
xcodebuild -project "$PROJ" -scheme "Mi Speaks" -destination "generic/platform=iOS Simulator" \
  -configuration Debug -derivedDataPath "$DD" -allowProvisioningUpdates CODE_SIGNING_ALLOWED=NO build >/dev/null
APP="$DD/Build/Products/Debug-iphonesimulator/Mi Speaks.app"

cap() { # <sim> <subdir>
  local udid; udid=$(xcrun simctl list devices available | grep -F "$1 (" | head -1 | grep -oE '[0-9A-F-]{36}')
  [ -z "$udid" ] && { echo "  ✗ no sim: $1"; return; }
  xcrun simctl boot "$udid" 2>/dev/null; xcrun simctl bootstatus "$udid" -b >/dev/null 2>&1
  xcrun simctl status_bar "$udid" override --time "9:41" --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 2>/dev/null
  xcrun simctl install "$udid" "$APP"
  mkdir -p "docs/appstore-screenshots/$2/raw"
  xcrun simctl terminate "$udid" "$BUNDLE" 2>/dev/null; sleep 1
  xcrun simctl launch "$udid" "$BUNDLE" -MiSpeaksScreenshotMode 1 >/dev/null 2>&1
  sleep 6
  xcrun simctl io "$udid" screenshot "docs/appstore-screenshots/$2/raw/01-editor.png" 2>/dev/null && echo "  ✓ $2 01-editor"
}
cap "$IPHONE" iphone
cap "$IPAD" ipad
echo "• Frame: monkr render docs/appstore-screenshots/MiSpeaks-{iphone,ipad}.monkr --screenshots <raw/*> --out <dir> --save"
