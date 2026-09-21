# Asset packs

The Studio Voices model does not ship inside the app. It is an **Apple-hosted Background Assets**
pack, uploaded to App Store Connect separately from the build and fetched when someone turns on
Studio Voices.

| Pack | Contents | Size | Manifest |
|---|---|---|---|
| `studio-voices` | `kokoro-v1_0.safetensors`, 28 `.npy` voice packs, `config.json` | ~324 MB | `studio-voices.json` |

## Why not On-Demand Resources

Two costs, both gone now:

- **ODR content must exist at BUILD time**, so ~325 MB had to be fetched into the working copy
  before every archive, including every Xcode Cloud run. `ci_post_clone.sh` no longer does this.
- **ODR ties a pack to an app *version*.** Apple's own words: the system "does not have any notion
  of understanding whether the files in an asset pack are identical across app versions" — so all
  325 MB came down again after every app update.

ODR is also deprecated as of iOS 27.

Bundling is not an option here the way it was for the study databases in Scripture Alone: 324 MB of
fp32 weights are incompressible and would land on everyone who never turns Studio Voices on.

## Uploading

Needed **whenever the model changes**, and once before the first build that expects it. A build
cannot fetch a pack that was never uploaded; the installer falls back to the HuggingFace mirror.

```bash
./scripts/fetch-studio-voices.sh          # populates Resources/StudioVoices (gitignored)
rm -f /tmp/studio-voices.aar              # ba-package will NOT overwrite, and says nothing useful
xcrun ba-package package Tools/asset-packs/studio-voices.json -o /tmp/studio-voices.aar
xcrun altool --upload-asset-pack /tmp/studio-voices.aar --apple-id <APPLE_ID> \
    --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID"
xcrun altool --list-asset-pack-versions --apple-id <APPLE_ID> \
    --asset-pack-identifier studio-voices --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID"
```

## Things that bite

Every one of these is validated only at **App Store delivery**. Xcode Cloud reports nothing beyond
`Preparing build for App Store Connect failed`; the only description is the ITMS email.

- **The identifier cannot contain dots** — App Store Connect rejects it with `PARAMETER_ERROR`.
  `StudioVoiceSource.assetPackID` must match `assetPackID` in the manifest exactly.
- **The extension must embed into the app *wrapper*, not the products directory.** Xcode's default
  for an ExtensionKit extension is `dstSubfolderSpec = 16`; during an archive that is not where the
  app is installed, and the appex lands in a stray `.app`. This project pins the copy phase to
  `wrapper` + `Extensions`.
- **No `EXPrincipalClass`.** `@main` emits a `__swift5_entry` section and the two together are
  `ITMS-90979: Disallowed Info.plist key`. Declare only `EXExtensionPointIdentifier`.
- **`import ExtensionFoundation`** or `@main` fails at archive time only.
- **The app must declare Apple hosting**: `BAAppGroupID`, `BAHasManagedAssetPacks`,
  `BAUsesAppleHosting` in `Mi-Speaks-Info.plist`, and *no other* `BA*` key. If App Store Connect
  demands `BAManifestURL` or `BAMaxInstallSize`, it read the app as self-hosted — that means one of
  those three is missing, not that the legacy keys are wanted.
- **The app group must be ASSIGNED to the extension's bundle ID**, not merely enabled. The public
  App Store Connect API cannot do it (`settings` accepts only `ICLOUD_VERSION`,
  `DATA_PROTECTION_PERMISSION_LEVEL`, `APPLE_ID_AUTH_APP_CONSENT`). Developer Portal → Identifiers →
  `com.blaineam.Mi-Speaks.assets` → App Groups → Configure. Otherwise the generated profile carries
  an empty `application-groups` array, codesign strips the entitlement, and you get `ITMS-90958`.
- **A pack update applies to app versions already installed**, including older ones. A change to the
  model's layout must stay readable by older builds, or ship under a new `assetPackID`.
- **The download policy is `onDemand` on purpose.** `essential` would block app launch on 310 MB.

## Validate locally instead of pushing

Each Xcode Cloud round trip is ~10 minutes and tells you nothing. This creates no build record:

```bash
xcodebuild archive … -allowProvisioningUpdates \
  -authenticationKeyPath ~/.appstoreconnect/private_keys/AuthKey_<ID>.p8 \
  -authenticationKeyID <ID> -authenticationKeyIssuerID <ISSUER>
xcodebuild -exportArchive …   # method: app-store-connect
xcrun altool --validate-app -f "Mi Speaks.ipa" --type ios \
  --apiKey <ID> --apiIssuer <ISSUER> --output-format json
```

Use `-authenticationKeyPath`; bare `-allowProvisioningUpdates` headless signs Xcode out of the
Apple ID.
