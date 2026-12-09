#!/bin/zsh
# Ensure the Mi Speaks CloudKit schema exists in Development, then guide
# the one-click Production deploy.
#
# The watch app reads speech bodies from the MiSpeaksSpeech record type
# (fields: text [String], clientModifiedAt [Date/Time]; fetched by record
# name only, so no queryable indexes are required). TestFlight/App Store
# builds talk to Production, which 404s until the schema is deployed there.
#
# What this script can do (cktool management token required —
# `xcrun cktool save-token`): import/refresh the record type in the
# DEVELOPMENT environment. What it cannot do: deploy to Production —
# cktool has no production import/deploy ("endpoint not applicable in the
# environment 'production'"); that promotion is Console-only.
#
# After this script succeeds, finish with ONE CLICK:
#   https://icloud.developer.apple.com → container
#   iCloud.com.blaineam.Mi-Speaks → Development environment →
#   "Deploy Schema Changes…" → review (MiSpeaksSpeech + 2 fields) → Deploy.

set -euo pipefail

TEAM_ID="8ZVSPZYSVF"
CONTAINER_ID="iCloud.com.blaineam.Mi-Speaks"
SCHEMA_FILE="$(mktemp -t mispeaks-schema).ckdb"

cat > "$SCHEMA_FILE" <<'SCHEMA'
DEFINE SCHEMA

    RECORD TYPE MiSpeaksSpeech (
        "___createTime" TIMESTAMP,
        "___createdBy"  REFERENCE,
        "___etag"       STRING,
        "___modTime"    TIMESTAMP,
        "___modifiedBy" REFERENCE,
        "___recordID"   REFERENCE QUERYABLE,
        clientModifiedAt TIMESTAMP,
        text            STRING,
        GRANT WRITE TO "_creator",
        GRANT CREATE TO "_icloud",
        GRANT READ TO "_creator"
    );
SCHEMA

echo "▶ importing MiSpeaksSpeech into Development ($CONTAINER_ID)"
xcrun cktool import-schema \
  --team-id "$TEAM_ID" \
  --container-id "$CONTAINER_ID" \
  --environment development \
  --file "$SCHEMA_FILE"

echo "✓ Development schema ready."
echo ""
echo "Finish with one click (cktool cannot deploy to Production):"
echo "  https://icloud.developer.apple.com → $CONTAINER_ID →"
echo "  Development → 'Deploy Schema Changes…' → Deploy"
