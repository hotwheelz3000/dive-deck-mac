#!/bin/bash
# Build and verify a universal disk image without installing or launching the app.
set -euo pipefail
cd "$(dirname "$0")"
if (( $# > 1 )) || [[ $# == 1 && "$1" != --notarize ]]; then
  echo "Usage: ./package-dmg.sh [--notarize]" >&2
  exit 2
fi
if [[ "${1:-}" == --notarize ]]; then
  if [[ "${DIVE_DECK_SIGN_IDENTITY:-}" != "Developer ID Application:"* || -z "${DIVE_DECK_NOTARY_PROFILE:-}" ]]; then
    echo "Set DIVE_DECK_SIGN_IDENTITY and DIVE_DECK_NOTARY_PROFILE for distribution." >&2
    exit 2
  fi
fi
command -v uvx >/dev/null || { echo "Install uv to run dmgbuild." >&2; exit 1; }
test -s ../LICENSE || { echo "The release requires the repository LICENSE file." >&2; exit 1; }
DIVE_DECK_UNIVERSAL=1 ./build-app.sh
app="$PWD/.build/DiveDeck.app"
version="$(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")"
name="DiveDeck-$version-universal.dmg"
stage="$(mktemp -d "$PWD/.build/disk.XXXXXX")"
mount="$stage/check"
dmg="$stage/$name"
cleanup() {
  if [[ -e "$mount/DiveDeck.app" ]]; then
    hdiutil detach "$mount" -quiet || return
  fi
  rm -rf "$stage"
}
trap cleanup EXIT

xcrun swift Packaging/DiskBackground.swift "$stage"
uvx --python 3.13 --from dmgbuild==2.0.0 dmgbuild -s Packaging/dmg-settings.py \
  -D app="$app" -D icon="$PWD/Assets/DiveDeck.icns" -D background="$stage/background.png" \
  "Dive Deck" "$dmg"

if [[ "${1:-}" == --notarize ]]; then
  bundle="$(plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist")"
  codesign --sign "$DIVE_DECK_SIGN_IDENTITY" --timestamp --identifier "$bundle.dmg" "$dmg"
  codesign --verify --strict "$dmg"
  if ! xcrun notarytool submit "$dmg" --keychain-profile "$DIVE_DECK_NOTARY_PROFILE" \
       --wait --output-format json > "$stage/notary.json" ||
     [[ "$(plutil -extract status raw -o - "$stage/notary.json")" != Accepted ]]; then
    echo "Notarization failed. Check the Apple submission with notarytool log." >&2
    plutil -extract id raw -o - "$stage/notary.json" >&2
    exit 1
  fi
  xcrun stapler staple "$dmg"
  xcrun stapler validate "$dmg"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
else
  echo "Local test image only. Use --notarize for distribution."
fi

hdiutil verify -quiet "$dmg"
mkdir "$mount"
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$mount" "$dmg"
test "$(readlink "$mount/Applications")" = /Applications
codesign --verify --strict --deep "$mount/DiveDeck.app"
cmp "$app/Contents/MacOS/DiveDeck" "$mount/DiveDeck.app/Contents/MacOS/DiveDeck"
cmp ../LICENSE "$mount/DiveDeck.app/Contents/Resources/LICENSE"
if [[ "${1:-}" == --notarize ]]; then
  spctl --assess --type execute --verbose=2 "$mount/DiveDeck.app"
fi
hdiutil detach -quiet "$mount"
(cd "$stage" && shasum -a 256 "$name" > SHA256SUMS.txt)
mv "$dmg" "$stage/SHA256SUMS.txt" .build/
printf 'Verified %s/.build/%s and wrote SHA256SUMS.txt\n' "$PWD" "$name"
