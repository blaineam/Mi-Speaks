#!/usr/bin/env bash
#
# Mi Speaks app-logic coverage gate (ratchet).
#
# Runs the hermetic unit suite ("Mi SpeaksTests" — no UI tests) with code
# coverage enabled, computes APP-LOGIC line coverage, and FAILS (exit 1) if it
# drops below MIN_COVERAGE. Raise MIN_COVERAGE as coverage grows; never lower it.
#
# APP-LOGIC coverage = covered/executable lines over all non-test SOURCES,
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
#     VC; its decisions and text handling live in Mi Speaks Share/
#     ShareContent.swift (compiled into the test bundle and gated) and its
#     file import in Utilities/Preparations.swift (gated)
#   - the Kokoro package's MLX-bound model code (Sources/Kokoro/KModel.swift,
#     VoiceLoader.swift, NN/*): neural inference on MLX, which aborts in the
#     iOS Simulator, so the simulator-hosted suite can never execute it (1,370
#     lines at 0%). Kokoro's plain-Swift files (KokoroConfig, VoiceDownloader,
#     AudioWriter, WeightConverter) still COUNT, at 0% until they get tests.
#     Before this exclusion the gate read 55.96% against MIN 58 on 2026-10-05
#     with no test lost: 6,312/10,546 app lines (59.9%) + Misaki 84% + Kokoro
#     0/1,621. With it: 62.07%. (The Kokoro target is not in every report —
#     an incremental build can leave it out — and without it the gate reads
#     ~63.3%; its plain files are ~1.3 points of that swing.)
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

# On the owner's Mac the simulator gate runs in the silent Tart guest, never on the host:
# gate-in-guest (~/.local/bin) syncs this repo to the guest and re-runs this very script there.
# GATE_LOCAL=1 forces a local run; CI / machines without the helper run locally as before.
if [[ -z "${GATE_IN_GUEST:-}" && -z "${GATE_LOCAL:-}" && -x "$HOME/.local/bin/gate-in-guest" ]]; then
  exec "$HOME/.local/bin/gate-in-guest" "$0" "$@"
fi

# ── The ratchet. Only raise, never lower. ──
# Measured 51.5–52.5% app-logic across three runs on 2026-06-11; the spread
# comes from host-app singletons (SpeechesManager and friends) executing
# during test-host launch. MIN sits at the worst observed run minus that
# ~1% launch variance so the gate never flakes on noise.
# 2026-10-05: 59.41% after the coverage push (StoreKit, Ari bridge, share
# extension, intents, cloud mirror, watch sync, Misaki…) → MIN 58.
MIN_COVERAGE="${MIN_COVERAGE:-58}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCHEME="Mi Speaks"
TEST_TARGET="Mi SpeaksTests"
DD="/tmp/mispeaks-coverage-dd"
XCRESULT="/tmp/mispeaks-coverage-$$.xcresult"

echo "=== Mi Speaks app-logic coverage gate (min ${MIN_COVERAGE}%) ==="

# ── Simulator selection ──────────────────────────────────────────────────────
# Resolve a CONCRETE device UDID instead of passing a bare `name=`. Machines
# routinely carry several iOS runtimes exposing identically-named devices (this
# one has 26.5 plus two distinct 27.0 builds, all with an "iPhone 17 Pro"), and
# an unpinned name makes the destination ambiguous: xcodebuild either hangs
# before the first test or dies with
#   "Mach error -308 - (ipc/mig) server died - Failed to install or launch the
#    test runner".
# A UDID is unambiguous by construction. Selection prefers the newest iOS
# runtime, then the device names below, with a stable UDID tiebreak so repeat
# runs land on the same simulator.
SIM_SELECT_PY='
import json, re, sys
# Never the "iPhone Duo" rig simulators (reserved for screenshot capture).
PREFERRED = ["iPhone 17 Pro Max", "iPhone 17 Pro", "iPhone 17", "iPhone 17e"]
try:
    devices = json.load(sys.stdin).get("devices", {})
except Exception:
    sys.exit(0)
best = None
for runtime, devs in devices.items():
    m = re.search(r"SimRuntime\.iOS-(\d+)-(\d+)", runtime)
    if not m:
        continue
    version = (int(m.group(1)), int(m.group(2)))
    for d in devs:
        name = d.get("name", "")
        if not d.get("isAvailable") or not name.startswith("iPhone") or "Duo" in name:
            continue
        rank = PREFERRED.index(name) if name in PREFERRED else len(PREFERRED)
        key = (version, -rank, d["udid"])
        if best is None or key > best[0]:
            best = (key, d["udid"], "%s (iOS %d.%d)" % (name, version[0], version[1]))
if best:
    print("%s\t%s" % (best[1], best[2]))
'
SIM_LINE="$(xcrun simctl list devices available --json 2>/dev/null \
    | python3 -c "$SIM_SELECT_PY" 2>/dev/null || true)"
SIM_UDID="${SIM_LINE%%	*}"
SIM_LABEL="${SIM_LINE#*	}"
if [ -z "$SIM_UDID" ]; then
    echo "  no iOS simulator available → skipping coverage gate (exit 0)."
    exit 0
fi
echo "  simulator: $SIM_LABEL — $SIM_UDID"

# ── Code signing ─────────────────────────────────────────────────────────────
# MUST be signed. Mi Speaks reaches for an App Group
# (group.com.blaineam.Mi-Speaks — where the premium flag and the widget
# snapshot live), an iCloud KVS store, a CloudKit container and an iCloud
# Documents container. Built unsigned, every one of those entitlements
# silently no-ops and the tests that touch them fail for reasons that have
# nothing to do with the code under test.
#
# When the machine has no codesigning identity at all we skip cleanly (exit 0)
# rather than falling back to unsigned, which would produce exactly those bogus
# failures — same contract as the no-simulator skip, so an archive-only Xcode
# Cloud workflow stays green.
SIGN_TEAM="${SIGN_TEAM:-8ZVSPZYSVF}"
# Opt-in, set ONLY by gate-in-guest (the silent Tart guest holds no signing material and must
# never receive any): the iOS Simulator does not check provisioning, it only needs the entitlements
# embedded in the binary, which ad-hoc signing (identity "-") does. The ratchet, test selection and
# thresholds are unchanged; any entitlement-backed test that fails under it is a real finding to report.
SIGN_MODE=automatic
if ! security find-identity -v -p codesigning 2>/dev/null \
        | grep -qE '^ +[0-9]+\) [0-9A-F]{40} '; then
    if [ "${SIGN_ADHOC:-}" = "1" ] && [ -n "${GATE_IN_GUEST:-}" ]; then
        SIGN_MODE=adhoc
    else
        echo "  no codesigning identity available → skipping coverage gate (exit 0)."
        exit 0
    fi
fi
if [ "$SIGN_MODE" = adhoc ]; then
    echo "  signing: AD-HOC in the simulator (guest holds no identity); coverage ratchet runs with ad-hoc signing"
    SIGN_ARGS=(CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=YES)
else
    echo "  signing: automatic, team $SIGN_TEAM"
    SIGN_ARGS=(DEVELOPMENT_TEAM="$SIGN_TEAM" CODE_SIGN_STYLE=Automatic)
fi

# NO bare -allowProvisioningUpdates. A simulator build signs from the
# .entitlements file and the development certificate and needs no profile;
# with the flag and no API key, xcodebuild spends the INTERACTIVE Apple ID
# session headlessly, and a session that needs a 2FA refresh gets dropped —
# the "running QA signed me out of Xcode" bug Soren's runner fixed the same
# way. Only opt in when an App Store Connect API key is in the environment.
PROVISIONING_ARGS=()
if [ -n "${ASC_API_KEY_PATH:-}" ] && [ -n "${ASC_API_KEY_ID:-}" ] && [ -n "${ASC_API_ISSUER_ID:-}" ]; then
    PROVISIONING_ARGS=(-allowProvisioningUpdates
        -authenticationKeyPath "$ASC_API_KEY_PATH"
        -authenticationKeyID "$ASC_API_KEY_ID"
        -authenticationKeyIssuerID "$ASC_API_ISSUER_ID")
fi

rm -rf "$XCRESULT"
cd "$ROOT"
LOG="/tmp/mispeaks-coverage-$$.log"

# GitHub's 3-core Macs only (SOREN_BUILD_FIRST, set by the shared workflow): compile before the simulator's first
# start, then wait until that start has calmed down. Tests begun at a load of several hundred time out. The same
# tests and the same gate run afterwards; nothing is skipped.
ACTION=test
if [ "${SOREN_BUILD_FIRST:-}" = "1" ]; then
    if ! xcodebuild build-for-testing \
            -project "Mi Speaks.xcodeproj" \
            -scheme "$SCHEME" \
            -destination "generic/platform=iOS Simulator" \
            -enableCodeCoverage YES \
            -derivedDataPath "$DD" \
            "${SIGN_ARGS[@]}" \
            > "$LOG" 2>&1; then
        echo "  BUILD FAILED — log: $LOG"
        grep -E "error:" "$LOG" | head -20 || true
        tail -30 "$LOG"
        exit 1
    fi
    xcrun simctl boot "$SIM_UDID" 2>/dev/null || true
    xcrun simctl bootstatus "$SIM_UDID" > /dev/null 2>&1 || true
    limit=$(( $(sysctl -n hw.ncpu) * 4 ))
    for _ in $(seq 1 120); do      # 20 minutes at most
        load="$(sysctl -n vm.loadavg | awk '{print int($2)}')"
        [ "$load" -le "$limit" ] && break
        sleep 10
    done
    echo "  built first; load $load when the tests start"
    # StoreKit testing's very first call can hang on such a machine. One test wakes it here, result ignored; the
    # gate below still runs every test, that one included.
    xcodebuild test-without-building -project "Mi Speaks.xcodeproj" -scheme "$SCHEME" -derivedDataPath "$DD" \
        -destination "platform=iOS Simulator,id=$SIM_UDID" -parallel-testing-enabled NO \
        -only-testing:"$TEST_TARGET/PurchaseManagerStoreKitTests/testLoadProductsIsLoadedOnce" \
        -test-timeouts-enabled YES -default-test-execution-time-allowance 60 > "$LOG.warmup" 2>&1 \
        && echo "  warm-up: StoreKit testing answered" || echo "  warm-up: no answer, its service was restarted"
    ACTION=test-without-building
fi

if ! xcodebuild "$ACTION" \
        -project "Mi Speaks.xcodeproj" \
        -scheme "$SCHEME" \
        -only-testing:"$TEST_TARGET" \
        -destination "platform=iOS Simulator,id=$SIM_UDID" \
        -enableCodeCoverage YES \
        -parallel-testing-enabled NO \
        -test-timeouts-enabled YES \
        -default-test-execution-time-allowance 120 \
        -retry-tests-on-failure \
        -test-iterations 2 \
        -derivedDataPath "$DD" \
        -resultBundlePath "$XCRESULT" \
        ${PROVISIONING_ARGS[@]+"${PROVISIONING_ARGS[@]}"} \
        "${SIGN_ARGS[@]}" \
        > "$LOG" 2>&1; then
    echo "  UNIT TESTS FAILED — log: $LOG"
    grep -E "error: -\[" "$LOG" | cut -c1-400 | head -20 || true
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
    # Sibling Tether package (TetherKit, with its own tests) only appears in the release layout
    "*/Tether/swift/*",
    "*/Mi Speaks/Views/*",
    "*/Mi Speaks Widgets/MiSpeaksWidgets.swift",
    "*/Mi Speaks Watch/WatchPlayerView.swift",
    "*/Mi Speaks Watch/WatchSpeechListView.swift",
    "*/Mi Speaks Watch/MiSpeaksWatchApp.swift",
    "*/Mi Speaks Share/ShareViewController.swift",
    "*/DerivedSources/*", "*GeneratedAssetSymbols*",
    "*/Packages/Kokoro/Sources/Kokoro/KModel.swift",
    "*/Packages/Kokoro/Sources/Kokoro/VoiceLoader.swift",
    "*/Packages/Kokoro/Sources/Kokoro/NN/*",
]
files = {}
for t in d["targets"]:
    # Test bundles are NOT skipped wholesale: the share extension's logic
    # (Mi Speaks Share/ShareContent.swift) is compiled into the unit-test
    # bundle to be exercised, and that instance is its best-covered one. The
    # test sources themselves are excluded by path below.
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
    # The files with the most lines no test runs: where new tests count.
    worst = sorted(files.values(), key=lambda f: f["coveredLines"] - f["executableLines"])[:40]
    for f in worst:
        print(f"    {f['lineCoverage']*100:5.1f}%  {f['coveredLines']:5}/{f['executableLines']:<5}  {f['path'].rsplit('/',1)[-1]}")
    sys.exit(1)
print(f"  OK: >= MIN_COVERAGE={min_cov:.0f}%")
PYEOF

rm -rf "$XCRESULT" "/tmp/mispeaks-coverage-$$.json" "$LOG"
echo "=== coverage gate passed ==="
