#!/bin/bash
# One-time setup: fetches the pinned mGBA source and checks for build tools.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MGBA_TAG="0.10.5"   # Keep in sync with AcknowledgementsView.swift

for tool in cmake xcodegen git; do
    if ! command -v "$tool" >/dev/null; then
        echo "Missing $tool. Install it with: brew install $tool" >&2
        exit 1
    fi
done

if [ ! -d "$ROOT/Vendor/mgba/.git" ]; then
    echo "==> Fetching mGBA $MGBA_TAG"
    git clone --depth 1 --branch "$MGBA_TAG" https://github.com/mgba-emu/mgba.git "$ROOT/Vendor/mgba"
fi

echo "Setup done. Next: ./scripts/build-mgba.sh"
