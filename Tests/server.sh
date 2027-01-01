#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
export GOCACHE="$PWD/.build/go-cache" CGO_ENABLED=0 GOTOOLCHAIN=local
nix-shell -p go --run 'cd Server && go version && go test ./... && go build -trimpath -o ../.build/takt-server .'
mkdir -p .build/MacOS
./Terminal/build.sh "$PWD/.build" "$PWD/.build"
swiftc -D SHELL_TEST -D TAKT_GHOSTTY -import-objc-header Terminal/TaktVT.h .build/TaktVT.o .build/Frameworks/libghostty-vt.dylib Sources/ShellSession.swift -swift-version 6 -parse-as-library -module-cache-path "$PWD/.build/swift-cache" Tests/ServerSmoke.swift -o .build/MacOS/server-smoke
.build/MacOS/server-smoke .build/takt-server
