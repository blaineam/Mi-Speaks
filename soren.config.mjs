// soren.config.mjs — QA suites for Mi Speaks.
//
// Run locally:   node "../../_shared/soren/soren.mjs" run "Mi Speaks"
//                node "../../_shared/soren/soren.mjs" run "Mi Speaks" unit
//                node "../../_shared/soren/soren.mjs" doctor "Mi Speaks"
//
// Soren (🦉, the QA counterpart to Rocket) lives in _shared/soren and is pluggable
// per project via this file. See _shared/soren/docs/config.md for every field.
//
// LAYOUT NOTE: the git repo is NESTED — "Apps/Mi Speaks/Mi Speaks". Soren's
// discovery only scans one level (Apps/<Dir>/soren.config.mjs), so a one-line
// re-export shim lives at "Apps/Mi Speaks/soren.config.mjs" and points here.
// Because that shim makes the *resolved* config path the OUTER directory, `root`
// is pinned explicitly to this file's own directory rather than left to default.
// Every path in this repo contains a SPACE — keep quoting anything that hits a shell.
//
// SIMULATOR NOTE: `OS=latest` is not decoration. This machine carries three iOS
// runtimes (26.5 and TWO distinct 27.0 builds) exposing identically-named devices;
// an unpinned `name=…` destination is ambiguous and intermittently dies with
// "Mach error -308 (ipc/mig) server died" before a single test runs.

import { fileURLToPath } from 'node:url';
import { execFileSync } from 'node:child_process';

// DEDICATED UI SIMULATORS. The default "iPhone 17 Pro Max" / "iPad Pro 13-inch
// (M5)" devices are shared by every app's suites, and several agents (and Hopps)
// run UI suites at once; a Mi Speaks launch-test run left orphaned on the shared
// iPhone rotated it to landscape under Luma's UI suite (2026-10-05). The UI suites
// here run on simulators only Mi Speaks uses, created on first use on the newest
// iOS runtime and shut down afterwards (`shutdownSimulator`).
function dedicatedSimulator(name, deviceType, platform = 'iOS') {
  try {
    const list = (...a) => JSON.parse(execFileSync('xcrun', ['simctl', 'list', ...a, '--json'], { encoding: 'utf8' }));
    for (const devs of Object.values(list('devices').devices)) {
      const hit = devs.find((d) => d.name === name && d.isAvailable);
      if (hit) return `platform=${platform} Simulator,id=${hit.udid}`;
    }
    // Newest runtime first, then the next one: some runtimes serve a single device model only (27.2 comes in two, one just
    // for the newest iPhone), and creating any other device on those fails.
    const runtimes = list('runtimes').runtimes
      .filter((r) => r.platform === platform && r.isAvailable)
      .sort((x, y) => y.version.localeCompare(x.version, undefined, { numeric: true }));
    for (const runtime of runtimes) {
      try {
        const udid = execFileSync('xcrun', ['simctl', 'create', name, deviceType, runtime.identifier], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim();
        return `platform=${platform} Simulator,id=${udid}`;
      } catch { /* this runtime can't host the device: try the next */ }
    }
  } catch { /* no simctl on this host — fall through */ }
  return null;
}

// MiSpeaksUITestsLaunchTests sets runsForEachTargetApplicationUIConfiguration,
// which multiplies every test in the class by every appearance x orientation
// x LOCALIZATION the app ships. Observed 2026-10-05: testColdLaunch alone ran
// 455+ times over an hour without finishing, so `ui` had never completed under
// Soren. That class now holds only the per-configuration launch screenshot and
// is skipped by the UI suites (launch performance stays covered by
// MiSpeaksUITests.testLaunchPerformance); run it from Xcode when wanted. The
// launch BEHAVIOUR checks (cold, warm, repeated, both orientations) moved to
// MiSpeaksLaunchBehaviourTests, which runs once per pass and is in the gate.
// A run killed mid-class also leaves an orphaned xcodebuild driving the shared
// iPhone 17 Pro Max in landscape — it broke Luma's UI suite the same day.
const LAUNCH_TESTS = 'Mi SpeaksUITests/MiSpeaksUITestsLaunchTests';

export default {
  name: 'Mi Speaks',
  root: fileURLToPath(new URL('.', import.meta.url)),

  // Results of the GitHub runs join the QA board through `soren pull`.
  github: { repo: 'blaineam/Mi-Speaks', workflow: 'qa.yml' },

  suites: {
    // ── The hermetic unit suite: SentenceParser (the single source of truth for
    //    sentence splitting, shared by the reader, the intents and the watch —
    //    a break here silently desyncs word highlighting everywhere), the mockable
    //    TTSRenderer, VoiceCatalog's locale/Personal-Voice gating, the App Intents
    //    surface, ProgressSyncStore's last-write-wins merge, the WatchSpeechStore
    //    CloudKit mirror, PurchaseManager against a real SKTestSession, the Ari
    //    narration bridge, the share extension's logic (ShareContent), intent
    //    perform() premium gates, Watch Studio sync and the Misaki G2P package.
    unit: {
      type: 'xcodebuild-test',
      project: 'Mi Speaks.xcodeproj',
      scheme: 'Mi Speaks',
      // Dedicated simulator, like `ui`: since the 27.2 runtime landed, `name=iPhone 17 Pro Max,OS=latest`
      // matches nothing (the stock device only exists on 26.5/27.0), so xcodebuild exited 70 with
      // "Unable to find a destination" and no .xcresult. Resolve a concrete UDID on the newest runtime.
      destination: dedicatedSimulator('Mi Speaks UI iPhone 17 Pro Max', 'com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max')
        ?? 'platform=iOS Simulator,name=iPhone 17 Pro Max,OS=latest',
      shutdownSimulator: true,
      extraArgs: ['-only-testing:Mi SpeaksTests/PurchaseManagerStoreKitTests/testProbeDeclines', '-parallel-testing-enabled', 'NO', '-test-iterations', '2'],
      // GitHub's machines only: StoreKit testing's first call can hang there for good (see soren/docs/config.md).
      warmup: ['Mi SpeaksTests/PurchaseManagerStoreKitTests/testLoadProductsIsLoadedOnce'],
      description: 'Mi SpeaksTests — parser, TTS renderer, intents, sync, purchases',
    },

    // ── The app-logic coverage ratchet (min 58%), and also the archive-time gate
    //    (.local-ci.conf PREBUILD_CMD) — same script, one source of truth, so a drop
    //    is caught here rather than at archive time. It runs "Mi SpeaksTests" a
    //    second time with coverage on; that duplicate run is the price of the ratchet
    //    and is why it is a separate suite rather than folded into `unit`.
    //
    //    Two defects had to be fixed in the script before it could be wired in:
    //      1. it picked its simulator with `simctl list … | grep iPhone | head -1`
    //         and passed it to xcodebuild by NAME with no OS pin — this machine has
    //         three iOS runtimes exposing identically-named devices, so the
    //         destination was ambiguous and the run hung or died with
    //         "Mach error -308". It now resolves a concrete device UDID, which is
    //         unambiguous by construction.
    //      2. it forced CODE_SIGNING_REQUIRED=NO, so the App Group and iCloud
    //         entitlements silently no-op'd for exactly the reason spelled out on the
    //         `ui` suite below. It now signs with team 8ZVSPZYSVF, and skips cleanly
    //         (exit 0) when the machine has no codesigning identity at all, so the
    //         archive pipeline still works elsewhere.
    coverage: {
      type: 'cmd',
      cmd: './scripts/coverage-check.sh',
      description: 'app-logic coverage ratchet (min 58%)',
    },

    // ── The UI suite: real XCUITest assertions over the reader (sentence display,
    //    playback controls, the speed menu, the scrub slider), the saved-speeches
    //    list, edit mode, premium/help navigation, state restoration and
    //    accessibility labels — plus launch-performance baselines. Real tests, not a
    //    screenshot rig; the screenshot rig is a separate shell entry point
    //    (Tools/capture_screenshots.sh) and is intentionally NOT a suite.
    //
    //    SIGNED, with the team. Mi Speaks reaches for an App Group
    //    (group.com.blaineam.Mi-Speaks — where the premium flag and the widget
    //    snapshot live), an iCloud KVS store, a CloudKit container and an iCloud
    //    Documents container. Unsigned, those entitlements silently no-op: the
    //    speeches library comes up empty and list/restore assertions fail for
    //    reasons unrelated to the code under test.
    ui: {
      buildGroup: 'ui',   // one compile shared by ui, ipad-ui, all-iphone (same scheme, platform, signing)
      type: 'xcodebuild-test',
      project: 'Mi Speaks.xcodeproj',
      scheme: 'Mi Speaks',
      destination: dedicatedSimulator('Mi Speaks UI iPhone 17 Pro Max', 'com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max')
        ?? 'platform=iOS Simulator,name=iPhone 17 Pro Max,OS=latest',
      shutdownSimulator: true,
      signing: { team: '8ZVSPZYSVF' },
      extraArgs: ['-only-testing:Mi SpeaksUITests', `-skip-testing:${LAUNCH_TESTS}`, '-parallel-testing-enabled', 'NO'],
      description: 'Mi SpeaksUITests (signed — App Group + iCloud entitlements)',
    },

    // ── The shipped Mac platform: Mi Speaks runs on Apple-silicon Macs as
    //    "Designed for iPad" (SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD). BUILD-ONLY,
    //    deliberately. A Designed-for-iPad test host is the iOS binary under the
    //    SAME bundle id, App Group (group.com.blaineam.Mi-Speaks) and iCloud
    //    containers as the owner's installed Mi Speaks on this Mac — and unlike
    //    the simulator, the Mac is signed into iCloud, so the unit suite's
    //    library/KVS/premium-flag writes would land in real data and sync to the
    //    owner's iPhone (the Haven Mac-capture incident, 2026-09-24). Tried as a
    //    test run on 2026-10-05: the runner also hung before connecting. So this
    //    gate proves the app and its extensions compile and
    //    sign for the Mac destination; the logic itself runs in `unit`.
    mac: {
      type: 'xcodebuild-test',
      action: 'build',
      platform: 'macos',
      project: 'Mi Speaks.xcodeproj',
      scheme: 'Mi Speaks',
      destination: 'platform=macOS,variant=Designed for iPad,arch=arm64',
      signing: { team: '8ZVSPZYSVF' },
      description: 'build for the Mac (Designed for iPad, signed) — no test run, see note',
    },

    // ── The UI suite on iPadOS: the reader, library and sheets in the iPad
    //    size classes. Opt-in and slow (tagged 'ui'); run it on its own, never
    //    alongside `ui`, so only one simulator is up at a time.
    'ipad-ui': {
      buildGroup: 'ui',   // one compile shared by ui, ipad-ui, all-iphone (same scheme, platform, signing)
      type: 'xcodebuild-test',
      project: 'Mi Speaks.xcodeproj',
      scheme: 'Mi Speaks',
      destination: dedicatedSimulator('Mi Speaks UI iPad Pro 13-inch (M5)', 'com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB')
        ?? 'platform=iOS Simulator,name=iPad Pro 13-inch (M5),OS=latest',
      shutdownSimulator: true,
      signing: { team: '8ZVSPZYSVF' },
      extraArgs: ['-only-testing:Mi SpeaksUITests', `-skip-testing:${LAUNCH_TESTS}`, '-parallel-testing-enabled', 'NO'],
      tags: ['ui'],
      description: 'Mi SpeaksUITests on iPad Pro 13-inch (signed)',
    },
    // ── The watch app's own UI suite (Mi Speaks WatchUITests, shared scheme
    //    "Mi Speaks Watch"): the library list and empty state, the player's
    //    transport, and the playback-settings and voice sheets, in the watch's
    //    DEBUG-only -UITestMode (the screenshot flow's fictional library, no
    //    iCloud / CloudKit / WatchConnectivity, muted playback). On a dedicated
    //    watch simulator, created on first use and shut down afterwards.
    'watch-ui': {
      type: 'xcodebuild-test',
      project: 'Mi Speaks.xcodeproj',
      scheme: 'Mi Speaks Watch',
      destination: dedicatedSimulator('Mi Speaks UI Apple Watch Series 11 (46mm)', 'com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-11-46mm', 'watchOS')
        ?? 'platform=watchOS Simulator,name=Apple Watch Series 11 (46mm),OS=latest',
      shutdownSimulator: true,
      signing: { team: '8ZVSPZYSVF' },
      extraArgs: ['-only-testing:Mi Speaks WatchUITests', '-parallel-testing-enabled', 'NO'],
      tags: ['ui'],
      description: 'Mi Speaks WatchUITests on a dedicated Apple Watch simulator (signed)',
    },

    // ── Unit AND UI tests in ONE run on the dedicated iPhone simulator, so the
    //    coverage Soren records is the merged figure — the owner's 60% target is
    //    measured on this suite. Kokoro is left out of the figure for the same
    //    reason scripts/coverage-check.sh leaves its MLX code out: MLX aborts the
    //    process in the simulator (reference: MLX Aborts in the Simulator), so
    //    1370 of its 1621 lines can never execute here.
    'all-iphone': {
      buildGroup: 'ui',   // one compile shared by ui, ipad-ui, all-iphone (same scheme, platform, signing)
      type: 'xcodebuild-test',
      project: 'Mi Speaks.xcodeproj',
      scheme: 'Mi Speaks',
      destination: dedicatedSimulator('Mi Speaks UI iPhone 17 Pro Max', 'com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max')
        ?? 'platform=iOS Simulator,name=iPhone 17 Pro Max,OS=latest',
      shutdownSimulator: true,
      signing: { team: '8ZVSPZYSVF' },
      warmup: ['Mi SpeaksTests/PurchaseManagerStoreKitTests/testLoadProductsIsLoadedOnce'],   // as in unit
      extraArgs: ['-only-testing:Mi SpeaksTests', '-only-testing:Mi SpeaksUITests', `-skip-testing:${LAUNCH_TESTS}`, '-parallel-testing-enabled', 'NO'],
      coverageExclude: ['Kokoro'],
      tags: ['ui'],
      description: 'unit + UI tests in one run (merged coverage, Kokoro excluded)',
    },
  },

  // No separate build-only gate for the "Mi Speaks Share" / "Mi Speaks Widgets" /
  // "Mi Speaks Watch" schemes. Unlike Haven's HavenMac — a genuinely separate app
  // that nothing else compiles — all three are PBXTargetDependencies of the
  // "Mi Speaks" app and are copied in by its "Embed Foundation Extensions" /
  // "Embed Watch Content" phases, so building the `Mi Speaks` scheme already
  // compiles every one of them (the watch app against the watchOS simulator SDK).
  // Build-only suites would re-compile them for no extra signal. (Verified
  // 2026-10-05: a `Mi Speaks` simulator build produces Debug-watchsimulator.)
  // The watch's LOGIC (WatchPlayerModel, WatchSpeechStore, WatchStudioReceiver)
  // is compiled into the app and runs in `unit` on the iPhone simulator; the
  // watch app itself runs on a watchOS runtime in `watch-ui`.

  // Real migration surface: reading position and the speeches library are merged
  // last-write-wins across iPhone / iPad / Watch over iCloud KVS (ProgressSyncStore)
  // with the text bodies mirrored through CloudKit (SpeechCloudStore). Those merge
  // tests live in the unit target.
  migration: ['unit'],

  release: { requireGreen: ['unit', 'ui', 'coverage', 'mac', 'watch-ui', 'all-iphone'] },
};
