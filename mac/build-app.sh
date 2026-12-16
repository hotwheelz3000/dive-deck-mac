#!/bin/bash
# Build in a staging directory so failed signing leaves the last good app intact.
set -euo pipefail

if [[ "$(uname -s)" != Darwin ]]; then
  echo "Dive Deck requires macOS 14 or newer and the Swift toolchain." >&2
  exit 1
fi
cd "$(dirname "$0")"
os_version="$(sw_vers -productVersion)"
if (( ${os_version%%.*} < 14 )); then
  echo "Dive Deck requires macOS 14 or newer." >&2
  exit 1
fi
if ! xcrun --find swift >/dev/null 2>&1; then
  echo "Install Xcode 15 or later, or run xcode-select --install for the command line tools." >&2
  exit 1
fi

if [[ "${DIVE_DECK_UNIVERSAL:-0}" == 1 ]]; then
  binaries=()
  for arch in arm64 x86_64; do
    args=(--triple "$arch-apple-macosx14.0" --scratch-path "$PWD/.build/universal/$arch" -c release)
    swift build "${args[@]}" --product DiveDeck
    binaries+=("$(swift build "${args[@]}" --show-bin-path)/DiveDeck")
  done
else
  swift build -c release --product DiveDeck
  bin_dir="$(swift build -c release --show-bin-path)"
fi
stage="$(mktemp -d .build/package.XXXXXX)"
trap 'rm -rf "$stage"' EXIT
app="$stage/DiveDeck.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 644 Assets/DiveDeck.icns "$app/Contents/Resources/DiveDeck.icns"
binary="$app/Contents/MacOS/DiveDeck"
if [[ "${DIVE_DECK_UNIVERSAL:-0}" == 1 ]]; then
  xcrun lipo -create "${binaries[@]}" -output "$binary"
  # Remove the linker's debug map, which contains absolute object file paths.
  xcrun strip -S "$binary"
  chmod 755 "$binary"
  xcrun lipo "$binary" -verify_arch arm64 x86_64
  if LC_ALL=C grep -aFq "$PWD/" "$binary"; then
    echo "The universal executable contains a local build path." >&2
    exit 1
  fi
else
  install -m 755 "$bin_dir/DiveDeck" "$binary"
fi
if [[ -f ../LICENSE ]]; then
  install -m 644 ../LICENSE "$app/Contents/Resources/LICENSE"
fi
mkdir -p "$app/Contents/Resources/Replay"
install -m 644 Fixtures/Replay/warnings-{a,b}.mp4 "$app/Contents/Resources/Replay/"
install -m 644 Info.plist "$app/Contents/Info.plist"

plutil -lint "$app/Contents/Info.plist"
executable="$(plutil -extract CFBundleExecutable raw -o - "$app/Contents/Info.plist")"
if [[ "$executable" != DiveDeck || ! -x "$app/Contents/MacOS/$executable" ]]; then
  echo "Missing or mismatched DiveDeck executable." >&2
  exit 1
fi

# Default to a local ad hoc signature. A consistent certificate can help macOS
# recognize subsequent builds when checking Screen Recording permission.
identity="${DIVE_DECK_SIGN_IDENTITY:--}"
if [[ "$identity" == "Developer ID Application:"* ]]; then
  codesign --force --sign "$identity" --timestamp --options runtime \
    --entitlements DiveDeck.entitlements "$app"
else
  codesign --force --sign "$identity" --timestamp=none "$app"
fi
codesign --verify --strict --verbose=2 "$app"

rm -rf .build/DiveDeck.app
mv "$app" .build/DiveDeck.app
printf 'Built %s/.build/DiveDeck.app\n' "$PWD"
