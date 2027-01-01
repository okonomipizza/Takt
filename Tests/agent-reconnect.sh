#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
stage="$(mktemp -d /private/tmp/takt-agent.XXXXXXXX)"
export TAKT_CACHE="$PWD/.build"
mkdir -p "$TAKT_CACHE"
./Server/build.sh "$stage/takt-server"
"$stage/takt-server" daemon "$stage/server.sock" "$stage" &
pid=$!
trap 'kill "$pid" 2>/dev/null || true; wait "$pid" || true' EXIT
sources=$(sed -n '/swiftc .* -D PROBE /s/^.*"\$cache" \(Sources\/.*\) Tests\/ReleaseTests.swift.*/\1/p' build.sh)
swiftc -D PROBE -D AGENT_RECONNECT_TEST -swift-version 6 -module-cache-path "$TAKT_CACHE/swift-cache" $sources Tests/AgentReconnect.swift -o "$stage/client"
for scenario in Codex Pi before after; do
    agent=Codex
    if [[ "$scenario" == Pi ]]; then agent=Pi; fi
    dir="$stage/$scenario"
    mkdir "$dir"
    cat > "$dir/fake-cli" <<'SCRIPT'
#!/bin/bash
set -eu
echo start >> launched
read -r init
if [[ "$1" == app-server ]]; then
    echo '{"id":1,"result":{"userAgent":"fixture"}}'
    read -r initialized
    read -r start
    if [[ -f Number.swift ]]; then
printf '{"id":2,"result":{"thread":{"id":"t"},"sandbox":{"type":"readOnly","networkAccess":false},"cwd":"%s","approvalPolicy":"on-request","approvalsReviewer":"user"}}\n' "$PWD"
IFS= read -r -t 5 question
printf '%s\n' '{"id":3,"result":{"turn":{"id":"u"}}}' \
  '{"method":"item/started","params":{"threadId":"t","turnId":"u","item":{"type":"fileChange","id":"I","changes":[{"path":"Number.swift","kind":{"type":"update"},"diff":"@@ -1 +1 @@\n-let number = 7\n+let number = 8"}]}}}' \
  '{"id":8,"method":"item/fileChange/requestApproval","params":{"threadId":"t","turnId":"u","itemId":"I"}}'
IFS= read -r -t 12 decision
case "$decision" in
  *'"accept"'*) test "$(cat Number.swift)" = 'let number = 7'
      printf 'let number = 8\n' > Number.swift
      reply=accepted ;;
  *'"decline"'*) reply=declined ;;
  *) exit 1 ;;
esac
        echo sent >> sent
        echo "$reply" >> decisions
    else
    echo '{"id":2,"result":{"thread":{"id":"t"}}}'
    read -r question
    echo sent >> sent
    echo '{"id":3,"result":{"turn":{"id":"u"}}}'
    fi
    echo '{"method":"item/agentMessage/delta","params":{"threadId":"t","delta":"前半"}}'
    sleep 1
    echo '{"method":"item/agentMessage/delta","params":{"threadId":"t","delta":"後半"}}'
    echo '{"method":"turn/completed","params":{"threadId":"t","turn":{"id":"u","status":"completed"}}}'
else
    echo '{"id":"takt","type":"response","command":"get_state","success":true,"data":{}}'
    read -r question
    echo sent >> sent
    echo '{"type":"message_update","assistantMessageEvent":{"type":"text_delta","delta":"前半"}}'
    sleep 1
    echo '{"type":"message_update","assistantMessageEvent":{"type":"text_delta","delta":"後半"}}'
    echo '{"type":"agent_settled","aborted":false}'
fi
if read -r -t 3 extra; then echo duplicate >> sent; fi
SCRIPT
    chmod 700 "$dir/fake-cli"
    case "$scenario" in before|after) echo 'let number = 7' > "$dir/Number.swift";; esac
    result=0
    "$stage/client" "$dir" "$agent" begin || result=$?
    test "$result" = 42
    if [[ "$scenario" == before ]]; then test ! -e "$dir/decisions"; fi
    sleep 0.25
    "$stage/client" "$dir" "$agent" resume
    test "$(cat "$dir/launched")" = start
    test "$(cat "$dir/sent")" = sent
    case "$scenario" in
        before) test "$(cat "$dir/decisions")" = declined ;;
        after) test "$(cat "$dir/decisions")" = accepted ;;
    esac
done
