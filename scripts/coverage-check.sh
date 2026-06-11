#!/usr/bin/env bash
#
# Mi Speaks app-logic coverage gate (ratchet).
#
# Runs the hermetic unit suite ("Mi SpeaksTests" — no UI tests) with code
# coverage enabled, computes APP-LOGIC line coverage, and FAILS (exit 1) if it
# drops below MIN_COVERAGE. Raise MIN_COVERAGE as coverage grows; never lower it.
#
# APP-LOGIC coverage = covered/executable lines over all non-test targets,
# deduplicated per source file (files compiled into several targets count
# once, at their best-covered instance), MINUS the explicit exclusions below.
# Exclusions are explicit by design — never silent:
#   - test bundles (*Tests.xctest, *UITests.xctest)
#   - app SwiftUI view bodies (Mi Speaks/Views/*): their coverage comes
#     incidentally from the test HOST app launching and rendering, which is
#     nondeterministic run-to-run (measured ±4% swings in ContentView alone)
#     — unusable under a ratchet, and view bodies aren't unit-testable logic
#   - widget/watch SwiftUI view bodies (pure UI; exercised by screenshot
#     flows, not unit tests):
#       Mi Speaks Widgets/MiSpeaksWidgets.swift
#       Mi Speaks Watch/WatchPlayerView.swift
#       Mi Speaks Watch/WatchSpeechListView.swift
#       Mi Speaks Watch/MiSpeaksWatchApp.swift
#   - share-extension UI (Mi Speaks Share/ShareViewController.swift): UIKit
#     VC; its shared import logic lives in Utilities/Preparations.swift,
#     which IS gated (91% covered)
#   - generated code (*/DerivedSources/*, *GeneratedAssetSymbols*)
#   - previews: no standalone preview files exist; #Preview blocks inside
#     retained logic files still count against coverage (acceptable noise)
#
# Skips cleanly (exit 0) when no iOS simulator runtime is available, so an
# archive-only Xcode Cloud workflow stays green.
#
# Env:
#   MIN_COVERAGE   gate threshold, integer percent (default: ratchet below)

set -euo pipefail

# ── The ratchet. Only raise, never lower. ──
# Measured 51.5–52.5% app-logic across three runs on 2026-06-11; the spread
# comes from host-app singletons (SpeechesManager and friends) executing
# during test-host launch. MIN sits at the worst observed run minus that
# ~1% launch variance so the gate never flakes on noise.
MIN_COVERAGE="${MIN_COVERAGE:-50}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCHEME="Mi Speaks"
TEST_TARGET="Mi SpeaksTests"
DD="/tmp/mispeaks-coverage-dd"
XCRESULT="/tmp/mispeaks-coverage-$$.xcresult"

echo "=== Mi Speaks app-logic coverage gate (min ${MIN_COVERAGE}%) ==="

SIM_NAME="$(xcrun simctl list devices available 2>/dev/null \
    | grep -E '^\s+iPhone' | head -1 | sed -E 's/^ +//; s/ \([0-9A-F-]+\).*//')"
if [ -z "$SIM_NAME" ]; then
    echo "  no iOS simulator available → skipping coverage gate (exit 0)."
    exit 0
fi
echo "  simulator: $SIM_NAME"

rm -rf "$XCRESULT"
cd "$ROOT"
LOG="/tmp/mispeaks-coverage-$$.log"
if ! xcodebuild test \
        -project "Mi Speaks.xcodeproj" \
        -scheme "$SCHEME" \
        -only-testing:"$TEST_TARGET" \
        -destination "platform=iOS Simulator,name=$SIM_NAME" \
        -enableCodeCoverage YES \
        -parallel-testing-enabled NO \
        -derivedDataPath "$DD" \
        -resultBundlePath "$XCRESULT" \
        CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO \
        > "$LOG" 2>&1; then
    echo "  UNIT TESTS FAILED — log: $LOG"
    tail -30 "$LOG"
    exit 1
fi
echo "  unit suite passed."

xcrun xccov view --report --json "$XCRESULT" > "/tmp/mispeaks-coverage-$$.json"

python3 - "$MIN_COVERAGE" "/tmp/mispeaks-coverage-$$.json" << 'PYEOF'
import json, fnmatch, sys
min_cov = float(sys.argv[1])
d = json.load(open(sys.argv[2]))
EXCLUDE = [
    "*/Mi SpeaksTests/*", "*/Mi SpeaksUITests/*",
    "*/Mi Speaks/Views/*",
    "*/Mi Speaks Widgets/MiSpeaksWidgets.swift",
    "*/Mi Speaks Watch/WatchPlayerView.swift",
    "*/Mi Speaks Watch/WatchSpeechListView.swift",
    "*/Mi Speaks Watch/MiSpeaksWatchApp.swift",
    "*/Mi Speaks Share/ShareViewController.swift",
    "*/DerivedSources/*", "*GeneratedAssetSymbols*",
]
files = {}
for t in d["targets"]:
    if t["name"].endswith("Tests.xctest"):
        continue
    for f in t["files"]:
        p = f["path"]
        if any(fnmatch.fnmatch(p, pat) for pat in EXCLUDE):
            continue
        prev = files.get(p)
        if prev is None or f["coveredLines"] > prev["coveredLines"]:
            files[p] = f
cov = sum(f["coveredLines"] for f in files.values())
ex = sum(f["executableLines"] for f in files.values())
pct = 100.0 * cov / ex if ex else 0.0
print(f"  app-logic coverage: {pct:.2f}% ({cov}/{ex} lines, {len(files)} files)")
print(f"  raw total (no exclusions): {d['lineCoverage']*100:.2f}%")
if pct < min_cov:
    print(f"  FAIL: below MIN_COVERAGE={min_cov:.0f}%")
    worst = sorted(files.values(), key=lambda f: f["lineCoverage"])[:8]
    for f in worst:
        print(f"    {f['lineCoverage']*100:5.1f}%  {f['path'].rsplit('/',1)[-1]}")
    sys.exit(1)
print(f"  OK: >= MIN_COVERAGE={min_cov:.0f}%")
PYEOF

rm -rf "$XCRESULT" "/tmp/mispeaks-coverage-$$.json" "$LOG"
echo "=== coverage gate passed ==="
