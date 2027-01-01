#!/bin/bash
set -eu
cd "$(dirname "$0")"
minimum="$(plutil -extract LSMinimumSystemVersion raw Info.plist)"
cache="${TAKT_CACHE:-$HOME/Library/Caches/TaktBuild}"
mkdir -p "$cache"
cache="$(cd "$cache" && pwd -P)"
app="../Takt.app/Contents"
mkdir -p "$app/MacOS"
./Server/build.sh "$(cd "$app/MacOS" && pwd -P)/takt-server"
codesign --force --sign - "$app/MacOS/takt-server"
cp "$app/MacOS/takt-server" "$cache/takt-server"
vt="$(mktemp -d)"
./Terminal/build.sh "$app" "$vt"
flags=(-D TAKT_GHOSTTY -import-objc-header Terminal/TaktVT.h "$vt/TaktVT.o" "$app/Frameworks/libghostty-vt.dylib")
mkdir -p "$vt/MacOS" "$vt/Frameworks"
cp "$app/Frameworks/libghostty-vt.dylib" "$vt/Frameworks/"
swiftc -target "arm64-apple-macosx$minimum" -swift-version 6 -module-cache-path "$cache" Sources/TerminalText.swift Tests/VT.swift "${flags[@]}" -o "$vt/MacOS/VT"
"$vt/MacOS/VT"
swiftc -target "arm64-apple-macosx$minimum" -D PROBE -swift-version 6 -module-cache-path "$cache" Sources/Releases.swift Sources/Evaluation.swift Sources/Backup.swift Sources/RemoteAgent.swift Sources/Remote.swift Sources/RunLedger.swift Sources/EditReview.swift Sources/ExecutionLog.swift Sources/Microphone.swift Sources/VoiceTarget.swift Sources/Artifact.swift Sources/AgentChannel.swift Sources/AgentRun.swift Sources/SessionFile.swift Sources/Worktree.swift Sources/Library.swift Sources/MergeSummary.swift Sources/History.swift Sources/GitCommit.swift Sources/Patch.swift Sources/Core.swift Sources/Jev.swift Tests/ReleaseTests.swift Tests/EvaluationTests.swift Tests/BackupTests.swift Tests/RemoteTests.swift Tests/ReviewTests.swift Tests/LibraryTests.swift Tests/Protocol.swift Tests/Probe.swift -o "$cache/probe"
if test -n "${TAKT_RELEASE_REPOSITORY:-}"; then
    "$cache/probe" --validate-release-source "$TAKT_RELEASE_REPOSITORY"
fi
"$cache/probe" "$@"
./Whisper/build.sh "$cache" "$vt" "$app/Resources" "$app/Frameworks"
cat Terminal/TaktVT.h Whisper/TaktWhisper.h > "$vt/TaktBridge.h"
flags=(-D TAKT_GHOSTTY -D TAKT_WHISPER -import-objc-header "$vt/TaktBridge.h" "$vt/TaktVT.o" "$app/Frameworks/libghostty-vt.dylib" "$app/Frameworks/libTaktWhisper.dylib")
swiftc -target "arm64-apple-macosx$minimum" -swift-version 6 -module-cache-path "$cache" Sources/*.swift "${flags[@]}" -o "$app/MacOS/Takt"
mkdir -p "$app/Resources"
cp -R Skills/takt-artifact "$app/Resources/"
cp Sources/DJI-LICENSE "$app/Resources/DJI-LICENSE"
cp Info.plist "$app/Info.plist"
if test -n "${TAKT_RELEASE_REPOSITORY:-}"; then
    plutil -insert TaktReleaseRepository -string "$TAKT_RELEASE_REPOSITORY" "$app/Info.plist"
fi
codesign --force --sign - ../Takt.app
codesign --verify --strict ../Takt.app
