#!/bin/bash
# Run after validate.sh and test-scenarios.sh. No installations or live controls.
set -euo pipefail
cd "$(dirname "$0")"
if [[ ! -d .build/DiveDeck.app || ! -f .build/Scenarios/Report.json ]]; then
  echo 'Build Dive Deck with ./validate.sh and run ./test-scenarios.sh first.' >&2
  exit 1
fi
stage="$(mktemp -d .build/kit.XXXXXX)"
trap 'rm -rf "$stage"' EXIT
root="$stage/Dive Deck Tests"
app="$root/Playground.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" .build/Previews
bin="$app/Contents/MacOS/Playground"
swiftc -O -target "$(uname -m)-apple-macosx14.0" Fixtures/HelperPlayground.swift -o "$bin"
install -m 644 Assets/DiveDeck.icns "$app/Contents/Resources/DiveDeck.icns"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>io.github.techman44.DiveDeck.Playground</string>
  <key>CFBundleExecutable</key><string>Playground</string>
  <key>CFBundleName</key><string>Playground</string>
  <key>CFBundleIconFile</key><string>DiveDeck.icns</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
plutil -lint "$app/Contents/Info.plist"
codesign --force --timestamp=none --sign - "$app"
"$bin" --export-preview "$PWD/.build/Previews/Playground.png"
test -s .build/Previews/Playground.png
if [[ ! -s .build/Previews/Twilight.png ]]; then
  DIVE_DECK_PREVIEW_DIR="$PWD/.build/Previews" swift test --filter PreviewExportTests.testExportNativePreviews
fi
ditto .build/DiveDeck.app "$root/DiveDeck.app"
cp .build/Previews/Twilight.png .build/Scenarios/Report.{json,md} "$root/"
cp ../docs/DESKTOP-SCENARIOS.md "$root/Start here.txt"
ditto -c -k --keepParent "$root" "$stage/DiveDeck-Test-Kit.zip"
ditto -x -k "$stage/DiveDeck-Test-Kit.zip" "$stage/check"
for app in DiveDeck Playground; do
  codesign --verify --strict "$stage/check/Dive Deck Tests/$app.app"
done
for clip in a b; do
  cmp "Fixtures/Replay/warnings-$clip.mp4" "$stage/check/Dive Deck Tests/DiveDeck.app/Contents/Resources/Replay/warnings-$clip.mp4"
done
mv "$stage/DiveDeck-Test-Kit.zip" .build/
echo "Created .build/DiveDeck-Test-Kit.zip"
