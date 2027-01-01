#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./Tests/server.sh
swiftc -D SHELL_TEST -D TAKT_GHOSTTY -import-objc-header Terminal/TaktVT.h .build/TaktVT.o .build/Frameworks/libghostty-vt.dylib Sources/ShellSession.swift Sources/ShellView.swift -swift-version 6 -parse-as-library -module-cache-path "$PWD/.build/swift-cache" Tests/ShellUI.swift -o .build/MacOS/shell-ui
.build/MacOS/shell-ui "$PWD/.build/takt-server" "$PWD/.build/shell-"
