#!/bin/zsh
# PocketPlay
# Copyright (C) 2026 rzed13
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Archives a Release build and uploads it to App Store Connect (TestFlight).
#
#   scripts/testflight.sh            archive + upload
#   scripts/testflight.sh --no-upload   archive + export an .ipa only
#
# Each run gets a new build number (UTC date and time, e.g. 202612071652),
# so uploads never clash. The version shown to testers is MARKETING_VERSION
# in project.yml. Signing uses the team and bundle ID in project.yml.
set -euo pipefail
cd "$(dirname "$0")/.."

UPLOAD=1
[[ "${1:-}" == "--no-upload" ]] && UPLOAD=0

BUILD_NUMBER=$(date -u +%Y%m%d%H%M)
ARCHIVE=build/archives/PocketPlay-$BUILD_NUMBER.xcarchive
EXPORT_DIR=build/export-$BUILD_NUMBER
TEAM=$(awk '/DEVELOPMENT_TEAM:/ {print $2; exit}' project.yml)

xcodegen generate -q

echo "Archiving build $BUILD_NUMBER for team $TEAM..."
xcodebuild -project PocketPlay.xcodeproj -scheme PocketPlay -configuration Release \
    -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" \
    -allowProvisioningUpdates CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
    archive | grep -E "error:|warning: .*signing|ARCHIVE (SUCCEEDED|FAILED)"

OPTIONS=build/ExportOptions.plist
DESTINATION=$([[ $UPLOAD == 1 ]] && echo upload || echo export)
cat > "$OPTIONS" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key><string>app-store-connect</string>
    <key>destination</key><string>$DESTINATION</string>
    <key>teamID</key><string>$TEAM</string>
    <key>signingStyle</key><string>automatic</string>
    <key>uploadSymbols</key><true/>
    <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST

echo "Exporting ($DESTINATION)..."
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT_DIR" \
    -exportOptionsPlist "$OPTIONS" -allowProvisioningUpdates

echo "Done: build $BUILD_NUMBER"
