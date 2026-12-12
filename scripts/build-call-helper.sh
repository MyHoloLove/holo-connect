#!/bin/bash
# Builds holo.connect's phone-side call audio helper (android/call-audio) into
# Resources/holo-call-audio.jar, a dex jar run on the phone with app_process.
#
# Needs a JDK (17+) and the Android SDK's d8 and platform android.jar.
# Environment: JAVA_HOME, ANDROID_HOME (defaults below suit Homebrew installs).
set -euo pipefail
cd "$(dirname "$0")/.."

: "${JAVA_HOME:=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home}"
: "${ANDROID_HOME:=/opt/homebrew/share/android-commandlinetools}"
export JAVA_HOME PATH="$JAVA_HOME/bin:$PATH"

PLATFORM="$(ls -d "$ANDROID_HOME"/platforms/android-3[3-9]* 2>/dev/null | sort -V | tail -1)"
[[ -f "$PLATFORM/android.jar" ]] || { echo "No Android platform (API 33+) in $ANDROID_HOME/platforms" >&2; exit 1; }
D8="$(ls -d "$ANDROID_HOME"/build-tools/* 2>/dev/null | sort -V | tail -1)/d8"
[[ -x "$D8" ]] || D8="$(command -v d8)"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

javac --release 11 -Xlint:-options -classpath "$PLATFORM/android.jar" -d "$WORK/classes" \
  $(find android/call-audio/src -name '*.java')
"$D8" --min-api 33 --lib "$PLATFORM/android.jar" --output "$WORK" $(find "$WORK/classes" -name '*.class')
(cd "$WORK" && zip -q -X holo-call-audio.jar classes.dex)
cp "$WORK/holo-call-audio.jar" Resources/holo-call-audio.jar
echo "Built Resources/holo-call-audio.jar ($(wc -c < Resources/holo-call-audio.jar | tr -d ' ') bytes, against $(basename "$PLATFORM"))"
