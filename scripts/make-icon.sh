#!/bin/bash
# Rebuilds the app icon after changing it. The results are checked in, so a normal build doesn't
# need this (or Icon Composer).
#
#   Resources/AppIcon.icon   The icon: layers for macOS 26 and later, which draws them as glass and
#                            makes the dark, clear and tinted versions. Opens in Icon Composer.
#   Resources/Assets.car     That, compiled.
#   Resources/AppIcon.icns   The same picture for macOS 14 and 15, drawn by make-icon.swift.
#   docs/icon.png            For the README.
#
# Needs Xcode 26 or later.
set -euo pipefail
cd "$(dirname "$0")/.."

swift scripts/make-icon.swift Resources

OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
# actool finds the icon only by its full path, and otherwise carries on without it.
xcrun actool "$PWD/Resources/AppIcon.icon" --compile "$OUT" --app-icon AppIcon --platform macosx --target-device mac \
  --minimum-deployment-target 14.0 --output-partial-info-plist "$OUT/icon.plist" --output-format human-readable-text
cp "$OUT/Assets.car" Resources/Assets.car

ICTOOL="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"
if [ -x "$ICTOOL" ]; then
  "$ICTOOL" "$PWD/Resources/AppIcon.icon" --export-image --output-file docs/icon.png --platform macOS --rendition Default \
    --width 256 --height 256 --scale 2 >/dev/null
fi
echo "Icon rebuilt"
