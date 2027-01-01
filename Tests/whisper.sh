#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
cache="${TAKT_CACHE:-$HOME/Library/Caches/TaktBuild}"
mkdir -p "$cache"
cache="$(cd "$cache" && pwd -P)"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/MacOS" "$stage/Frameworks"
./Whisper/build.sh "$cache" "$stage" "$stage" "$stage/Frameworks"
say -v Kyoko -o "$stage/line.aiff" '変更後の六行目だけ修正して。'
afconvert -f caff -d LEF32@16000 -c 1 "$stage/line.aiff" "$stage/mono.caf"
swiftc -swift-version 6 -module-cache-path "$cache" -D TAKT_WHISPER -import-objc-header Whisper/TaktWhisper.h Sources/Whisper.swift Sources/LocalTranscription.swift Tests/WhisperTest.swift "$stage/Frameworks/libTaktWhisper.dylib" -o "$stage/MacOS/check"
"$stage/MacOS/check" "$stage/ggml-small.bin" "$stage/line.aiff" "$stage/mono.caf"
