#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
echo "Building Dive Deck. The first build may take a few minutes."
./build-app.sh
echo "Opening Dive Deck. Look for its icon in the menu bar."
open .build/DiveDeck.app
