# Security Audit Report — Mi-Speaks iOS App

**Date:** 2026-04-06
**Scope:** Full codebase review of Mi-Speaks (native iOS/macOS TTS application)
**Auditor:** Automated security analysis

---

## Executive Summary

Mi-Speaks is a SwiftUI-based text-to-speech iOS app with no external dependencies and no backend server. The primary attack surface consists of: (1) the in-app purchase/entitlement system, (2) iCloud-synced data storage, (3) the share extension that accepts external input, and (4) file processing pipelines for PDFs, images, and URLs.

**3 CRITICAL** and **10 HIGH** severity findings were identified.

---

## CRITICAL Findings

### CRITICAL-1: Premium Entitlement Stored as Plain Boolean in UserDefaults — Trivially Bypassable

- **Files:** `Mi Speaks/Utilities/EntitlementManager.swift:11-14`, `Mi Speaks/Utilities/PurchaseManager.swift:84`
- **Description:** The entire premium system relies on a single `@AppStorage("hasPremium")` boolean in a shared `UserDefaults` suite (`group.com.blaineam.Mi-Speaks`). On a jailbroken device (or via tools like iMazing/FLEX), an attacker can set `hasPremium = true` in the app group plist and unlock all premium features without purchasing. Every feature gate in the app reads this boolean — none re-verify against StoreKit's `Transaction.currentEntitlements`.
- **Impact:** Complete bypass of all premium features (unlimited text, saved speeches, audio export, turbo speed).
- **Recommendation:** Verify `Transaction.currentEntitlements` at feature gate points. Store entitlement state in Keychain (encrypted) if caching is needed.

### CRITICAL-2: Path Traversal in ADadta File Operations — No Key Sanitization

- **File:** `Mi Speaks/Utilities/ADadta.swift:118, 122, 126-129`
- **Description:** `storeValue`, `getValue`, and `remove` construct file paths by directly appending a caller-supplied `key` string: `Destination.appendingPathComponent(key + ".plist")`. There is zero validation that `key` doesn't contain `../`. The class is a public singleton (`ADadta.shared`), so any current or future consumer inherits this risk.
- **Impact:** Arbitrary file read/write/delete within the app's sandbox and iCloud container.
- **Recommendation:** Sanitize `key` parameter — strip path separators, validate against a regex like `^[a-zA-Z0-9_-]+$`.

### CRITICAL-3: iCloud Document Container Marked Public + Unsafe Plist Deserialization

- **Files:** `Mi-Speaks-Info.plist:9-10`, `Mi Speaks/Utilities/ADadta.swift:53, 129`
- **Description:** `NSUbiquitousContainerIsDocumentScopePublic` is `true`, making the iCloud Documents directory visible in the Files app. `ADadta` reads these files using `NSArray(contentsOf:)` — a legacy API that deserializes plist data with no type validation (returned as `[Any]?`). Any app or user with Files access can inject crafted plist files that are then deserialized without validation.
- **Impact:** Data integrity compromise via iCloud-synced malicious plists. Denial of service through crafted data.
- **Recommendation:** Set `NSUbiquitousContainerIsDocumentScopePublic` to `false`. Replace `NSArray(contentsOf:)` with `Codable` + explicit type validation.

---

## HIGH Findings

### HIGH-1: No Server-Side Receipt Validation

- **File:** `Mi Speaks/Utilities/PurchaseManager.swift:47-69`
- **Description:** Purchase verification is entirely client-side via StoreKit 2's `VerificationResult`. No server-side receipt validation exists. On jailbroken devices, tools like LocalIAPStore can hook StoreKit to fake successful purchases.
- **Recommendation:** Add server-side receipt validation via App Store Server API.

### HIGH-2: Expired Subscriptions Persist Due to Missing Set Clear

- **File:** `Mi Speaks/Utilities/PurchaseManager.swift:71-85`
- **Description:** `updatePurchasedProducts()` iterates `Transaction.currentEntitlements` and adds to `purchasedProductIDs`, but never clears the set first. Expired subscriptions that simply stop appearing in `currentEntitlements` (rather than appearing with a `revocationDate`) remain in the set indefinitely, granting perpetual premium access.
- **Recommendation:** Clear `purchasedProductIDs` before iterating `currentEntitlements`.

### HIGH-3: Force-Cast of iCloud Data Causes Crash (Denial of Service)

- **File:** `Mi Speaks/Utilities/SpeechesManager.swift:35`
- **Description:** `as! [Speech]` force-cast on data from `NSUbiquitousKeyValueStore` (synced from iCloud). Tampered or corrupted iCloud data crashes the app on launch.
- **Recommendation:** Replace `as!` with `as?` and handle the nil case gracefully.

### HIGH-4: SSRF via Unvalidated URL Fetching

- **Files:** `Mi Speaks/Utilities/Preparations.swift:50`, `Mi Speaks Share/ShareViewController.swift:298-339`
- **Description:** `Data(contentsOf: url)` and `URLSession.shared.dataTask` accept arbitrary URLs with no scheme validation, domain allowlisting, or size limits. A malicious share intent could cause the app to fetch internal network resources or exhaust memory with a large response.
- **Recommendation:** Validate URL schemes (allow only `https://`), add size/timeout limits.

### HIGH-5: Share Extension Logs Sensitive User Content

- **File:** `Mi Speaks Share/ShareViewController.swift:84, 109, 168, 181, 273`
- **Description:** `NSLog` calls expose the first 100 characters of user-shared text, filenames, and content details to the system console. On jailbroken devices or during debugging, this is visible to other processes.
- **Recommendation:** Remove `NSLog` calls that include user content, or use `os_log` with private data redaction.

### HIGH-6: Security-Scoped Resource Leak on Error Paths

- **File:** `Mi Speaks/Utilities/Preparations.swift:45-63`
- **Description:** When `startAccessingSecurityScopedResource()` succeeds but subsequent operations fail, `stopAccessingSecurityScopedResource()` is never called. Repeated leaks can exhaust the system limit, disabling file import functionality.
- **Recommendation:** Use `defer { url.stopAccessingSecurityScopedResource() }` immediately after `startAccessing`.

### HIGH-7: `fatalError()` in Production Code Path

- **File:** `Mi Speaks/Utilities/SpeakEasy.swift:430`
- **Description:** `fatalError("unknown buffer type: \(buffer)")` in the audio export flow. A non-PCM audio buffer crashes the app in production.
- **Recommendation:** Replace `fatalError()` with error handling that fails gracefully.

### HIGH-8: Unvalidated Share Extension Input into TTS Engine

- **File:** `Mi Speaks/Utilities/SpeakEasy.swift:134-157`
- **Description:** `processSpeechQueue()` reads strings from shared `UserDefaults` written by the share extension. Data flows directly into `AVSpeechUtterance` and `ADadta` plist storage with no sanitization, size validation, or content filtering. A malicious app sharing content could cause memory exhaustion.
- **Recommendation:** Add size limits and content sanitization for share extension input.

### HIGH-9: Thread-Unsafe Restore with TOCTOU Race Condition

- **File:** `Mi Speaks/Utilities/SpeechesManager.swift:84-128`
- **Description:** `restore()` runs in `Task.detached`, reads data on a background thread, and mutates `self.speeches` on the main queue. The `isRestoring`/`hasRestored` flags are checked and set from both threads without synchronization — a TOCTOU race that can cause duplicate speeches or data corruption.
- **Recommendation:** Use an `actor` or serial `DispatchQueue` for thread-safe state management.

### HIGH-10: HTML Parser Vulnerable to ReDoS

- **File:** `Mi Speaks Share/ShareViewController.swift:383-467`
- **Description:** ~20 regex patterns applied sequentially against full HTML bodies. Several use nested quantifiers prone to catastrophic backtracking. A crafted HTML page shared to the extension could freeze it until the OS kills it.
- **Recommendation:** Use an HTML parser library instead of regex, or add input size limits and regex timeouts.

---

## Summary

| Severity | Count | Key Themes |
|----------|-------|------------|
| CRITICAL | 3 | Premium bypass via UserDefaults, path traversal, public iCloud container with unsafe deserialization |
| HIGH | 10 | Missing server-side validation, DoS vectors, SSRF, information disclosure, race conditions, resource leaks |

The most impactful systemic issue is that **all premium enforcement relies on a single unprotected `Bool` in `UserDefaults`** — this is the root cause of CRITICAL-1 and amplifies every finding related to premium feature gates. The second systemic concern is the **iCloud data pipeline**: public container + unsafe deserialization + no input validation creates a chain from external attacker to app crash/corruption.
