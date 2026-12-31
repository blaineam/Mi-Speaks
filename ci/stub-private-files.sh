#!/bin/bash
# The project lists two files that are not in git. A clean checkout gets empty stand-ins so it can build and test; the app
# already treats a missing or empty list as "the Suite covers nothing". Never run over the real files.
# usage: stub-private-files.sh <project root>
set -eu
cd "$1"
mkdir -p "Resources/StudioVoices" "Mi Speaks/Suite"
[ -e "Mi Speaks/Suite/MillerSuiteRegistry.json" ] || echo '{"games":[],"utilities":[]}' > "Mi Speaks/Suite/MillerSuiteRegistry.json"
if [ ! -e "Mi Speaks/Suite/PaywallIcons.xcassets" ]; then
  mkdir -p "Mi Speaks/Suite/PaywallIcons.xcassets"
  echo '{"info":{"author":"xcode","version":1}}' > "Mi Speaks/Suite/PaywallIcons.xcassets/Contents.json"
fi
