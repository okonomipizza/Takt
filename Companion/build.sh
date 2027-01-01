#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
dir=$(mktemp -d)
trap 'rm -f "$dir/Model.swift" "$dir/sessions" "$dir/Parts.swift"; rmdir "$dir"' EXIT
{
echo 'import Foundation'
echo 'import SQLite3'
sed -n '/^struct Failure: /,/^}/p; /^enum WorkspacePath {/,/^}/p' Sources/Core.swift
sed -n '/^final class Connection {/,/^}/p' Sources/History.swift
sed -n '1,/^struct VisualReply {/p' Sources/Artifact.swift | sed '$d'
sed -n '/^struct LineIndex {/,/^}/p; /^struct PatchRow {/,/^}/p' Sources/Patch.swift
} > "$dir/Parts.swift"
if [ "${1:-}" = "--diagrams" ]; then
  swiftc -swift-version 6 -parse-as-library "$dir/Parts.swift" Companion/DiagramKit.swift Tests/Companion/DiagramKitTest.swift -o "$dir/sessions"
  shift
  "$dir/sessions" "$@"
  exit
fi
bash Companion/Syntax/build.sh
syntax=.build/reader-syntax
flags=(-DTAKT_SYNTAX -import-objc-header Companion/Syntax/Ink.h "$syntax/syntax.a")
if [ "${1:-}" = "--sessions" ]; then
  sed '/^@main struct TaktReader/,$d' Companion/Reader.swift > "$dir/Model.swift"
  swiftc "${flags[@]}" -swift-version 6 -parse-as-library "$dir/Parts.swift" Sources/{CompanionDiagrams,SourceReader}.swift Companion/DiagramKit.swift "$dir/Model.swift" Tests/Companion/Sessions.swift -o "$dir/sessions"
  TAKT_SYNTAX_TEST_DIR="$PWD/$syntax" "$dir/sessions"
  exit
fi
swiftc "${flags[@]}" -swift-version 6 -parse-as-library "$dir/Parts.swift" Sources/{CompanionDiagrams,SourceReader}.swift Companion/DiagramKit.swift Companion/Reader.swift -o ../TaktReader
(cd Server && nix-shell -p go --run 'go build -o ../../takt-companion-server .')
app=../TaktReader.app/Contents
mkdir -p "$app/MacOS" "$app/Resources"
rm -f "$app/Resources/SampleLines.json" "$app/Resources/diagrams.json"
cp -f "$syntax"/*.scm "$app/Resources/"
cp -f "$syntax/LICENSE" "$app/Resources/Tree-sitter-LICENSE"
cp -f Companion/Takt.icns "$app/Resources/"
cp ../TaktReader ../takt-companion-server "$app/MacOS/"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Takt Reader</string>
<key>CFBundleIconFile</key><string>Takt.icns</string>
<key>CFBundleIdentifier</key><string>local.takt.reader</string>
<key>CFBundleExecutable</key><string>TaktReader</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
</dict></plist>
PLIST
codesign --force --sign - "$app/MacOS/takt-companion-server"
codesign --force --sign - ../TaktReader.app
