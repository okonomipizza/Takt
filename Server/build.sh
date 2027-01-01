#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export GOCACHE="${TAKT_CACHE:-$PWD/../.build}/go-cache" CGO_ENABLED=0 GOTOOLCHAIN=local
export TAKT_HELPER="$1"
nix-shell -p go --run 'go test ./... && go build -trimpath -o "$TAKT_HELPER" .'
