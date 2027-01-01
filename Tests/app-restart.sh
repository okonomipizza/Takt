#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
stage="$(mktemp -d -t takt-restart)"
echo "$stage"
identifier="local.takt.restart.$(uuidgen)"
app="$stage/Takt.app/Contents"
build_fixture_app() {
    local source="$1"
    mkdir -p "$app/MacOS" "$app/Resources"
    cp -R "$source/Skills/takt-artifact" "$app/Resources/"
    cp "$source/Info.plist" "$app/"
    plutil -replace CFBundleIdentifier -string "$identifier" "$app/Info.plist"
    if [[ "$source" == "." ]]; then
        plutil -insert TaktReleaseRepository -string Example/NewBuild "$app/Info.plist"
    fi
    local flags=()
    if [[ "$source" == "." ]]; then
        ./Server/build.sh "$app/MacOS/takt-server"
        codesign --force --sign - "$app/MacOS/takt-server"
        ./Terminal/build.sh "$app" "$stage"
        flags=(-D TAKT_GHOSTTY -import-objc-header Terminal/TaktVT.h "$stage/TaktVT.o" "$app/Frameworks/libghostty-vt.dylib")
    fi
    local minimum="$(plutil -extract LSMinimumSystemVersion raw "$source/Info.plist")"
    local phase_flag=CURRENT_RESTART
    if [[ "$source" != "." ]]; then phase_flag=LEGACY_SEED; fi
    swiftc -D "$phase_flag" -target "arm64-apple-macosx$minimum" -swift-version 6 -D APP_RESTART_TEST -module-cache-path "${TAKT_CACHE:-$HOME/Library/Caches/TaktBuild}" "$source"/Sources/*.swift Tests/AppRestart.swift ${flags[@]+"${flags[@]}"} -o "$app/MacOS/Takt"
    codesign --force --sign - "$stage/Takt.app"
    codesign --verify --strict --deep "$stage/Takt.app"
}
run_fixture_phase() {
    printf %s "$1" > "$stage/phase"
    "$app/MacOS/Takt"
    test -s "$stage/$1.png"
}
if [[ "${1:-}" == --upgrade ]]; then
    mkdir "$stage/previous"
    git archive be943dc Sources Skills Info.plist | tar -xf - -C "$stage/previous"
    build_fixture_app "$stage/previous"
    run_fixture_phase seed
    mv "$stage/Takt.app" "$stage/previous/Takt.app"
    build_fixture_app .
    old="$stage/previous/Takt.app/Contents/Info.plist"
    test "$(plutil -extract CFBundleVersion raw "$old")" -lt "$(plutil -extract CFBundleVersion raw "$app/Info.plist")"
    test "$(plutil -extract CFBundleIdentifier raw "$old")" = "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")"
    echo "Replacing $(plutil -extract CFBundleShortVersionString raw "$old") with $(plutil -extract CFBundleShortVersionString raw "$app/Info.plist")"
else
    build_fixture_app .
    run_fixture_phase seed
fi
run_fixture_phase restore
printf 'let number = 7\n' > "$stage/Studio/Number.swift"
install -m 700 Tests/restart-pi.sh "$stage/fixture-pi"
run_fixture_phase changed
test -s "$stage/stream.png"
test -s "$stage/stream-failure.png"
echo "PASS compact streaming capture"
run_fixture_phase reopen
test -s "$stage/partial-fork.png"
test "$(sqlite3 -readonly "$stage/fixture.sqlite" "
    SELECT group_concat(status, ',') FROM (
        SELECT c.status FROM command_history c JOIN agent_runs r ON r.id=c.run_id
        WHERE r.agent='Pi' AND r.outcome='completed' AND c.exit_code IS NULL ORDER BY c.position
    )")" = '失敗,成功'
for database in "$stage/fixture.sqlite" "$stage/fixture.sqlite-wal"; do
    if test -f "$database"; then
        if LC_ALL=C grep -aFq -e 'Fixture: queue failed' -e 'Fixture: build succeeded' "$database"; then
            echo 'Unexpected terminal output in fixture database' >&2
            exit 1
        else
            test "$?" = 1
        fi
    fi
done
echo "PASS terminal receipts after reopen / no invented exit codes / no raw output in database or WAL"
test "$(sqlite3 -readonly "$stage/fixture.sqlite" "
    SELECT count(*) FROM takt_branches b
    JOIN agent_runs r ON r.reply=b.head
    JOIN composer_drafts d ON d.branch=b.id
    WHERE b.title='表示の確認' AND r.outcome='cancelled' AND r.draft='中断前の回答'
      AND d.quote LIKE 'Number.swift%' AND instr(d.quote,'中断前の回答')=0;
")" = 1
echo "PASS parent cancelled run and original pinned quote preserved"
test "$(wc -l < "$stage/fixture-invocations")" -eq 2
test "$(wc -l < "$stage/fixture-inspections")" -eq 1
echo "PASS one prompt-free inspection and exactly two explicit model requests across restart"
install -m 700 Tests/restart-codex.sh "$stage/fixture-codex"
(
    cd "$stage/Studio"
    export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
    unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
    git init -q
    git config --local user.name Fixture
    git config --local user.email fixture@localhost
    git add -- Number.swift
    git -c user.name=Fixture -c user.email=fixture@localhost -c core.hooksPath=/dev/null -c commit.gpgSign=false commit -qm fixture
)
mkdir "$stage/Studio/Sources"
printf 'let number = 123\n' > "$stage/Studio/Sources/Number.swift"
run_fixture_phase edit
test -s "$stage/named-file.png"
grep -Fxq 'let number = 123' "$stage/Studio/Sources/Number.swift"

(
    cd "$stage/Studio"
    test "$(git rev-list --count HEAD)" = 2
    test "$(git log -1 --format=%s)" = "数値を八に変更"
    test "$(git ls-tree --name-only HEAD)" = Number.swift
    test "$(git show HEAD:Number.swift)" = "let number = 8"
    git diff --cached --quiet
    echo "PASS one approved commit / exact message and tree / unstaged file excluded"
)
