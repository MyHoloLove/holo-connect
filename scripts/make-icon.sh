#!/bin/bash
# Rebuilds the app icon after changing it. The results are checked in, so a normal build doesn't
# need this (or Icon Composer).
#
#   Resources/AppIcon.icon   The icon: flat layers for macOS 26 and later, which makes the dark,
#                            clear and tinted versions from them. Opens in Icon Composer.
#   Resources/Assets.car     That, compiled.
#   Resources/AppIcon.icns   The same picture for macOS 14 and 15, drawn by make-icon.swift.
#   docs/icon.png            For the README.
#
# Needs Xcode 26 or later.
set -euo pipefail
cd "$(dirname "$0")/.."

swift scripts/make-icon.swift Resources --png docs/icon.png
sips -Z 512 docs/icon.png >/dev/null

OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
# actool finds the icon only by its full path, and otherwise carries on without it.
xcrun actool "$PWD/Resources/AppIcon.icon" --compile "$OUT" --app-icon AppIcon --platform macosx --target-device mac \
  --minimum-deployment-target 14.0 --output-partial-info-plist "$OUT/icon.plist" --output-format human-readable-text
cp "$OUT/Assets.car" Resources/Assets.car

echo "Icon rebuilt"
