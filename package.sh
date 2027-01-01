#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
version="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
test "$(uname -m)" = arm64
if [[ -n "${TAKT_CACHE:-}" && "$TAKT_CACHE" != /* ]]; then
    export TAKT_CACHE="$PWD/$TAKT_CACHE"
fi
output="${TAKT_OUTPUT:-$PWD/..}"
mkdir -p "$output"
output="$(cd "$output" && pwd -P)"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/Takt"
cp -R Sources Server Terminal Whisper Skills Tests Info.plist build.sh "$stage/Takt/"
(
  cd "$stage/Takt"
  ./build.sh
  ./Tests/render.sh
)
name="Takt-$version-arm64"
app="$stage/Takt.app"
if test -n "${TAKT_SIGN_IDENTITY:-}"; then
    codesign --force --timestamp --options runtime --sign "$TAKT_SIGN_IDENTITY" "$app/Contents/MacOS/takt-server"
    codesign --force --timestamp --options runtime --sign "$TAKT_SIGN_IDENTITY" "$app/Contents/Frameworks/libghostty-vt.dylib"
    codesign --force --timestamp --options runtime --sign "$TAKT_SIGN_IDENTITY" "$app/Contents/Frameworks/libTaktWhisper.dylib"
    codesign --force --timestamp --options runtime --entitlements Distribution.entitlements --sign "$TAKT_SIGN_IDENTITY" "$app"
    codesign -dv --verbose=4 "$app" 2>&1 | grep '^Authority=Developer ID Application:'
else
    name="$name-local"
fi
if test -n "${TAKT_NOTARY_PROFILE:-}"; then
    test -n "${TAKT_SIGN_IDENTITY:-}"
    ditto -c -k --keepParent "$app" "$stage/submit.zip"
    xcrun notarytool submit "$stage/submit.zip" --keychain-profile "$TAKT_NOTARY_PROFILE" --wait
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
    spctl --assess --type execute "$app"
elif test -n "${TAKT_SIGN_IDENTITY:-}"; then
    name="$name-unnotarized"
fi
archive="$name.zip"
ditto -c -k --keepParent "$app" "$stage/$archive"
ditto -x -k "$stage/$archive" "$stage/check"
verified="$stage/check/Takt.app"
codesign --verify --strict --deep "$verified"
test -x "$verified/Contents/MacOS/Takt"
test -s "$verified/Contents/Resources/whisper.cpp-LICENSE"
test -s "$verified/Contents/Resources/Whisper-Model-LICENSE"
echo "ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb  $verified/Contents/Resources/ggml-small.bin" | shasum -a 256 -c -
echo "PASS Whisper Small Q5_1 / model and licenses"
minimum="$(plutil -extract LSMinimumSystemVersion raw "$verified/Contents/Info.plist")"
binary="$verified/Contents/MacOS/Takt"
test "$(lipo -archs "$binary")" = arm64
actual="$(otool -l "$binary" | awk '$1=="minos" {print $2}')"
if [[ "$minimum" != "26.0" || "$actual" != "$minimum" ]]; then
    echo "Unexpected deployment target (Info.plist $minimum, Mach-O $actual)" >&2
    exit 1
fi
echo "PASS extracted app / arm64 / macOS $minimum / Info.plist and Mach-O agree"
if test -n "${TAKT_RELEASE_REPOSITORY:-}"; then
    test "$(plutil -extract TaktReleaseRepository raw "$verified/Contents/Info.plist")" = "$TAKT_RELEASE_REPOSITORY"
elif plutil -extract TaktReleaseRepository raw "$verified/Contents/Info.plist" >/dev/null 2>&1; then
    echo "Unexpected release repository" >&2
    exit 1
fi
test "$(plutil -extract CFBundleShortVersionString raw "$verified/Contents/Info.plist")" = "$version"
cmp "$verified/Contents/Resources/takt-artifact/SKILL.md" Skills/takt-artifact/SKILL.md
cmp "$verified/Contents/MacOS/Takt" "$app/Contents/MacOS/Takt"
(cd "$stage" && shasum -a 256 "$archive" > "$archive.sha256")
"${TAKT_CACHE:-$HOME/Library/Caches/TaktBuild}/probe" --verify-release-pair "$version" "$stage/$archive" "$stage/$archive.sha256"
cp "$stage/$archive" "$stage/$archive.sha256" "$output/"
(cd "$output" && shasum -a 256 -c "$archive.sha256")
echo "$output/$archive"
