#!/bin/bash
# Build the app from the exact source archive that accompanies it.
set -euo pipefail
cd "$(dirname "$0")"
test "$(git rev-parse --show-prefix)" = ""
revision=$(git rev-parse --verify HEAD)
if ! git diff --quiet "$revision" --; then
    echo "Commit tracked changes first. For a working-tree build use ./package.sh." >&2
    exit 1
fi
if [[ -n "${TAKT_CACHE:-}" && "$TAKT_CACHE" != /* ]]; then
    export TAKT_CACHE="$PWD/$TAKT_CACHE"
fi
output="${TAKT_OUTPUT:-$PWD/..}"
mkdir -p "$output"
output="$(cd "$output" && pwd -P)"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/release" "$stage/source tree"
git archive --format=zip --prefix=Takt/ -o "$stage/source.zip" "$revision" -- \
    Sources Server Terminal Whisper Skills Tests docs .github .gitignore AGENTS.md Distribution.entitlements \
    Info.plist README.md build.sh package.sh package-source.sh
ditto -x -k "$stage/source.zip" "$stage/source tree"
source_dir="$stage/source tree/Takt"
test ! -e "$source_dir/.git"
test -x "$source_dir/package.sh"
test -x "$source_dir/build.sh"
test -x "$source_dir/Tests/render.sh"
version=$(plutil -extract CFBundleShortVersionString raw "$source_dir/Info.plist")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
archive="Takt-source-$version.zip"
mv "$stage/source.zip" "$stage/release/$archive"
(cd "$stage/release" && shasum -a 256 "$archive" > "$archive.sha256")
echo "Building Takt $version from $revision"
TAKT_OUTPUT="$stage/release" "$source_dir/package.sh"
cp "$stage/release/"*.zip "$stage/release/"*.zip.sha256 "$output/"
(cd "$output" && shasum -a 256 -c "$archive.sha256")
echo "PASS source archive / extracted scripts / app built from $revision"
