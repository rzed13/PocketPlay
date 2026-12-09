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
#
# Signing in to App Store Connect: with an API key, nothing depends on an
# Xcode account sign-in. Put the key's .p8 file in
# ~/.appstoreconnect/private_keys/ and its IDs in ~/.appstoreconnect/pocketplay.env
# (kept outside the repository):
#
#   ASC_KEY_ID=<key ID>
#   ASC_ISSUER_ID=<issuer ID>
#   ASC_KEY_PATH=<optional: path to the .p8, default private_keys/AuthKey_<key ID>.p8>
#
# The same variables can be set in the environment instead. Without them the
# Xcode account (Xcode > Settings > Accounts) is used.
set -euo pipefail
cd "$(dirname "$0")/.."

UPLOAD=1
[[ "${1:-}" == "--no-upload" ]] && UPLOAD=0

BUILD_NUMBER=$(date -u +%Y%m%d%H%M)
ARCHIVE=build/archives/PocketPlay-$BUILD_NUMBER.xcarchive
EXPORT_DIR=build/export-$BUILD_NUMBER
TEAM=$(awk '/DEVELOPMENT_TEAM:/ {print $2; exit}' project.yml)

ASC_CONFIG="$HOME/.appstoreconnect/pocketplay.env"
[[ -f "$ASC_CONFIG" ]] && source "$ASC_CONFIG"
AUTH=()
if [[ -n "${ASC_KEY_ID:-}" ]]; then
    ASC_KEY_PATH="${ASC_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID}.p8}"
    [[ -f "$ASC_KEY_PATH" ]] || { echo "No API key file at $ASC_KEY_PATH" >&2; exit 1; }
    [[ -n "${ASC_ISSUER_ID:-}" ]] || { echo "ASC_ISSUER_ID is not set (see $ASC_CONFIG)" >&2; exit 1; }
    AUTH=(-authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "$ASC_KEY_ID"
          -authenticationKeyIssuerID "$ASC_ISSUER_ID")
    echo "Signing in to App Store Connect with API key $ASC_KEY_ID"
else
    echo "No API key configured: using the Xcode account sign-in"
fi

xcodegen generate -q

echo "Archiving build $BUILD_NUMBER for team $TEAM..."
xcodebuild -project PocketPlay.xcodeproj -scheme PocketPlay -configuration Release \
    -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" \
    -allowProvisioningUpdates "${AUTH[@]}" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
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
    -exportOptionsPlist "$OPTIONS" -allowProvisioningUpdates "${AUTH[@]}"

echo "Done: build $BUILD_NUMBER"
