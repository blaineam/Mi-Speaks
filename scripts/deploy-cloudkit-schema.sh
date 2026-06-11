#!/bin/zsh
# Deploy the Mi Speaks CloudKit schema from Development → Production.
#
# The watch app reads speech bodies from the MiSpeaksSpeech record type
# (fields: text [String], clientModifiedAt [Date/Time]; fetched by record
# name only, so no queryable indexes are required). Dev builds created the
# record type in the Development environment only — TestFlight/App Store
# builds talk to Production, which 404s ("Did not find record type") until
# the schema is deployed.
#
# One-time setup (needs a human; API keys cannot do this):
#   1. Open https://icloud.developer.apple.com → account menu (top right)
#      → "Tokens" → generate a *management token*.
#   2. Run `xcrun cktool save-token` and paste the token (stores in keychain).
#
# Then run this script (synchronous; exits non-zero on failure).
#
# Console alternative (no token): https://icloud.developer.apple.com →
# container iCloud.com.blaineam.Mi-Speaks → Development environment →
# "Deploy Schema Changes…" → review (should show MiSpeaksSpeech + its two
# fields as additions) → Deploy.

set -euo pipefail

TEAM_ID="8ZVSPZYSVF"
CONTAINER_ID="iCloud.com.blaineam.Mi-Speaks"
SCHEMA_FILE="$(mktemp -t mispeaks-schema).ckdb"

echo "▶ exporting Development schema for $CONTAINER_ID"
xcrun cktool export-schema \
    --team-id "$TEAM_ID" \
    --container-id "$CONTAINER_ID" \
    --environment development \
    --output-file "$SCHEMA_FILE"

if ! grep -q "MiSpeaksSpeech" "$SCHEMA_FILE"; then
    echo "✗ Development schema does not contain MiSpeaksSpeech — run a dev" >&2
    echo "  build (save a speech) first so CloudKit creates the record type." >&2
    exit 1
fi

echo "▶ validating against Production"
xcrun cktool validate-schema \
    --team-id "$TEAM_ID" \
    --container-id "$CONTAINER_ID" \
    --environment production \
    --file "$SCHEMA_FILE"

echo "▶ importing into Production"
xcrun cktool import-schema \
    --team-id "$TEAM_ID" \
    --container-id "$CONTAINER_ID" \
    --environment production \
    --file "$SCHEMA_FILE"

echo "✓ schema deployed to Production ($SCHEMA_FILE kept for reference)"
