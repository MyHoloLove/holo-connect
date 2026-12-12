#!/bin/bash
# Builds Relay.app and packages it as a drag-to-Applications disk image.
#
# Usage: scripts/make-dmg.sh
# Output: build/Relay-<version>.dmg
#
# Honors the same VERSION / BUILD_NUMBER / UNIVERSAL variables as build.sh.
set -euo pipefail
cd "$(dirname "$0")/.."

scripts/build.sh release

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' build/Relay.app/Contents/Info.plist)"
DMG="build/Relay-$VERSION.dmg"
STAGE="build/dmg"

rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
cp -R build/Relay.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"

hdiutil create -quiet -volname "Relay $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
rm -rf "$STAGE"

echo "Packaged $(pwd)/$DMG ($(du -h "$DMG" | cut -f1))"
