#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
minimum="$(plutil -extract LSMinimumSystemVersion raw Info.plist)"
out="$(mktemp -d)"
swiftc -target "arm64-apple-macosx$minimum" -swift-version 6 -D RENDER_TEST -module-cache-path "${TAKT_CACHE:-$HOME/Library/Caches/TaktBuild}" Sources/*.swift Tests/Render.swift -o "$out/Render"
cp Skills/takt-artifact/references/preview.json Skills/takt-artifact/SKILL.md "$out/"
cp -R Skills/takt-artifact "$out/"
cd "$out"
./Render
echo "$out"
