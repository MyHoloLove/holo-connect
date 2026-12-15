#!/bin/bash
# Builds holo.connect.app into ./build.
#
# Usage: scripts/build.sh [debug|release] [--open]
#
# Environment:
#   VERSION       Marketing version to stamp into the app (e.g. 1.0.12). Without it, this is a
#                 development build: "holo.connect Dev", with its own app ID, so it sits next to an
#                 installed copy in the Dock instead of being taken for it.
#   BUILD_NUMBER  Build number (CFBundleVersion). Defaults to Info.plist.
#   UNIVERSAL=1   Build for both Apple silicon and Intel.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
APP="build/holo.connect.app"

ARCH_FLAGS=()
if [[ "${UNIVERSAL:-0}" == "1" ]]; then
  ARCH_FLAGS=(--arch arm64 --arch x86_64)
fi

swift build -c "$CONFIG" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}
BIN="$(swift build -c "$CONFIG" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)/HoloConnect"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/HoloConnect"
# SwiftPM records the deployment target (14.0) as the SDK version, which makes macOS 26+
# draw the app in the legacy (pre-Liquid Glass) style. Record the real SDK instead.
SDK_VERSION="$(xcrun --show-sdk-version)"
xcrun vtool -set-build-version macos 14.0 "$SDK_VERSION" -replace -output "$APP/Contents/MacOS/HoloConnect.tmp" "$APP/Contents/MacOS/HoloConnect"
mv "$APP/Contents/MacOS/HoloConnect.tmp" "$APP/Contents/MacOS/HoloConnect"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# The app icon (see scripts/make-icon.sh): layers for macOS 26+, a picture for earlier ones.
cp Resources/Assets.car "$APP/Contents/Resources/Assets.car"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# The phone-side call audio helper (built by scripts/build-call-helper.sh).
cp Resources/holo-call-audio.jar "$APP/Contents/Resources/holo-call-audio.jar"

PLIST="$APP/Contents/Info.plist"
if [[ -n "${VERSION:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$PLIST"
else
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.holo.connect.dev" \
    -c "Set :CFBundleName holo.connect Dev" -c "Set :CFBundleDisplayName holo.connect Dev" "$PLIST"
fi
if [[ -n "${BUILD_NUMBER:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$PLIST"
fi

# Ad-hoc signature so macOS will launch it (no Apple Developer ID required).
codesign --force --sign - --timestamp=none "$APP" >/dev/null

echo "Built $(pwd)/$APP ($(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST"), $(lipo -archs "$APP/Contents/MacOS/HoloConnect"))"
if [[ "${2:-}" == "--open" ]]; then open "$APP"; fi
