#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
dir=$(mktemp -d)
trap 'rm -f "$dir/check"; rmdir "$dir"' EXIT
swiftc -swift-version 6 -parse-as-library Sources/{Core,Connection,Artifact,CompanionDiagrams}.swift Tests/Companion/DiagramTest.swift -o "$dir/check"
"$dir/check"
