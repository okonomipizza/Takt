#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
minimum="$(plutil -extract LSMinimumSystemVersion raw Info.plist)"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
cache="${TAKT_CACHE:-$HOME/Library/Caches/TaktBuild}"
mkdir -p "$cache"
say -v Kyoko -o "$stage/line.aiff" '変更後の六行目だけ修正して。'
swiftc -target "arm64-apple-macosx$minimum" -swift-version 6 -module-cache-path "$(cd "$cache" && pwd -P)" -D RENDER_TEST Sources/*.swift Tests/SpeechFile.swift -o "$stage/speech-test"
"$stage/speech-test" "$stage/line.aiff" "$@"
# Exercise the 16 kHz mono input format reported by Core Audio for the Bluetooth transmitter.
afconvert -f caff -d LEF32@16000 -c 1 "$stage/line.aiff" "$stage/mono.caf"
"$stage/speech-test" "$stage/mono.caf" --mono16 "$@"
