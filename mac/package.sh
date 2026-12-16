#!/bin/bash
# Create local test artifacts. This script never installs or launches the app.
set -euo pipefail
cd "$(dirname "$0")"
./build-app.sh
stage="$(mktemp -d .build/archive.XXXXXX)"
trap 'rm -rf "$stage"' EXIT

# Retain the executable bit and verify the unpacked app before publishing the ZIP.
ditto -c -k --keepParent .build/DiveDeck.app "$stage/DiveDeck.zip"
ditto -x -k "$stage/DiveDeck.zip" "$stage/check"
codesign --verify --strict "$stage/check/DiveDeck.app"

args=(--component .build/DiveDeck.app /Applications)
if [[ -n "${DIVE_DECK_INSTALLER_IDENTITY:-}" ]]; then
  args+=(--sign "$DIVE_DECK_INSTALLER_IDENTITY" --timestamp)
fi
productbuild "${args[@]}" "$stage/DiveDeck.pkg"
pkgutil --expand "$stage/DiveDeck.pkg" "$stage/expanded"
test -s "$stage/expanded/Distribution"
if [[ -n "${DIVE_DECK_INSTALLER_IDENTITY:-}" ]]; then
  pkgutil --check-signature "$stage/DiveDeck.pkg"
fi

mv "$stage/DiveDeck.zip" "$stage/DiveDeck.pkg" .build/
printf 'Created %s/.build/DiveDeck.zip and DiveDeck.pkg for local testing.\n' "$PWD"
echo "These artifacts have not been notarized. Gatekeeper may block downloads."
