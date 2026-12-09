# Security Audit

- **Last audit:** 2026-12-09 (AI-assisted, Claude, iterative loop)
- **Audited commit:** 59bc559 (main at start; fixes on branch sec-audit-2026-12)
- **Result:** clean after 2 passes plus an independent second-auditor rescan (3 passes, final clean), owner action pending (one low item)
- **Method:** see AUDIT-PROMPT.md template (checklist + fix-until-clean loop). Static review plus osv-scanner only; no builds or tests were run (heavy-work ban), so the fixes are parse-checked only.

Supersedes the 2026-04-06 report in SECURITY_AUDIT.md. Re-verified from that report: ADadta key sanitisation, iCloud container not public, no force casts, share-extension URL scheme checks and size caps, security-scoped resource defers, shared PDF inbox name validation, entitlement re-verification and revocation handling. All still hold.

## Findings fixed
| # | Severity | Area | Summary | Fix commit |
|---|----------|------|---------|------------|
| 1 | Medium | Supply chain | Studio voice packs (28 `.npy`, parsed as arrays) were downloaded from a third-party HuggingFace repo with no integrity check. All 28 SHA-256 digests pinned (taken from the verified cold copy, whose weights and config match the existing pins); tests added. | security commit 1 |
| 2 | Low | Path traversal | Ari narration bridge used the `id` field inside the job JSON (writable by any App Group member) in a temp file name. Now uses the validated URL job id only. | security commit 1 |
| 3 | Low | DoS | Watch StudioPack header length (UInt32 from file) was unbounded; capped at 16 MB. | security commit 1 |
| 4 | Low | Hardening | CloudKit schema script granted READ to `_world` on the speech record type. Private DB only, so no effect in practice; narrowed to `_creator`. | security commit 1 |
| 5 | Low | Path traversal | Rescan: `StudioVoice.isStudioVoice` accepted ANY string containing a comma as a blend, and each component was spliced into `voices/<component>.npy`. A voice id from an Ari job file (or the shared defaults) such as `x,../../y` could point the engine at any `.npy` in the sandbox. Every blend component must now be a catalog voice; `isVoiceInstalled` refuses non-catalog ids first (also in the simulator stub). Tests added. | security commit 2 |
| 6 | Low | DoS / crash | Rescan: Watch `StudioPackLibrary.install` trusted each clip's `offset`/`length` from the pack header (negative values trap, huge ones request a giant buffer). Clips must now lie wholly inside the file body (`StudioPack.validate`). Tests added incl. the 16 MB header cap, which had none. Standalone harness run against the real source. | security commit 2 |
| 7 | Low | DoS | Rescan: Ari job file and text were unbounded. Job file capped at 2 MB, text at 200,000 characters (answered with a failure). | security commit 2 |
| 8 | Low | Integrity | Rescan: Apple-hosted asset-pack voice copies used `try?` and were not hashed, so a copy that failed part-way left a short `.npy` that still counted as installed. Each voice is now verified against its pin and removed on any failure (it then shows as missing and is fetched from the mirror). `scripts/fetch-studio-voices.sh` now also checks every voice against the pins and forces https. | security commit 2 |

## Accepted risks (do not re-raise)
- Premium flag cached in the App Group UserDefaults; re-verified against StoreKit at launch (jailbreak-only bypass).
- Share extension loads a shared link fully into memory before truncating HTML; the extension is jetsam-limited and nothing persists. https/ATS default applies (no ATS exceptions).
- `mispeaks://render?job=` can be triggered by any app, but needs Premium and a job file in the App Group, which only group members can write.
- Kokoro package `VoiceDownloader` is unused by the app (downloads disabled in `VoiceLoader` by default).

## Owner action required
- Re-deploy the CloudKit development schema from `scripts/deploy-cloudkit-schema.sh` only if you want the dev/prod schema to match (cosmetic, private DB).
- If the voice pack files are ever re-published, update `StudioVoiceInstaller.voiceHashes` with them.
- Needs QA build: unit tests (`StudioVoiceInstallerIntegrityTests`, Ari bridge tests) and a Studio voice download on a clean install.

## History
| Date | Commit | Passes | Result |
|------|--------|--------|--------|
| 2026-04-06 | (see SECURITY_AUDIT.md) | 1 | 3 critical, 10 high reported, since remediated |
| 2026-12-09 | sec-audit-2026-12 | 2 | clean, 4 fixed |
| 2026-12-09 | sec-audit-2026-12 (independent rescan) | 3 | clean, 4 more fixed. All 28 voice pins plus config.json verified byte-for-byte against both the cold copy and the live HuggingFace files; mismatch fails safe (file deleted, installed voices untouched because `fetchVoice` skips installed packs). |
