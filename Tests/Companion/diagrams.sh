#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
dir=$(mktemp -d)
trap 'rm -f "$dir/Parts.swift" "$dir/check"; rmdir "$dir"' EXIT
{
    echo 'import Foundation'
    echo 'import SQLite3'
    sed -n '/^struct Failure: /,/^}/p; /^enum WorkspacePath {/,/^}/p' Sources/Core.swift
    sed -n '/^final class Connection {/,/^}/p' Sources/History.swift
    sed -n '1,/^struct VisualReply {/p' Sources/Artifact.swift | sed '$d'
} > "$dir/Parts.swift"
swiftc -swift-version 6 -parse-as-library "$dir/Parts.swift" Sources/CompanionDiagrams.swift Tests/Companion/DiagramTest.swift -o "$dir/check"
"$dir/check"
