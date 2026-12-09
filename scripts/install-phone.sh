#!/bin/zsh
# PocketPlay
# Copyright (C) 2026 rzed13
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Builds the release app and installs it on a connected or Wi-Fi-paired iPhone (install
# only), numbered like a TestFlight build (UTC date and time) rather than 1.
#   scripts/install-phone.sh <device-id>
set -euo pipefail
cd "$(dirname "$0")/.."
DEVICE="${1:?usage: scripts/install-phone.sh <device-id>}"
BUILD_NUMBER=$(date -u +%Y%m%d%H%M)
xcodebuild -project PocketPlay.xcodeproj -scheme PocketPlay -configuration Release \
    -destination 'generic/platform=iOS' -allowProvisioningUpdates -derivedDataPath build/dd-device-rel \
    CURRENT_PROJECT_VERSION="$BUILD_NUMBER" build | grep -E "error:|BUILD (SUCCEEDED|FAILED)"
xcrun devicectl device install app --device "$DEVICE" build/dd-device-rel/Build/Products/Release-iphoneos/PocketPlay.app >/dev/null
echo "Installed build $BUILD_NUMBER"
