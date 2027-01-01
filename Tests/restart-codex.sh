#!/bin/bash
set -eu
test "$1" = app-server
stage=$(cd "$(dirname "$0")" && pwd -P)
test "$(pwd -P)" = "$stage/Studio"
test -f Number.swift && ! test -L Number.swift
test "$(cat Number.swift)" = 'let number = 7'
IFS= read -r -t 5 init
printf '%s\n' '{"id":1,"result":{"userAgent":"fixture"}}'
IFS= read -r -t 5 initialized
IFS= read -r -t 5 start
case "$start" in *on-request*) ;; *) exit 1 ;; esac
printf '{"id":2,"result":{"thread":{"id":"fixture"},"sandbox":{"type":"readOnly","networkAccess":false},"cwd":"%s","approvalPolicy":"on-request","approvalsReviewer":"user"}}\n' "$PWD"
IFS= read -r -t 5 question
printf '%s\n' '{"id":3,"result":{"turn":{"id":"T"}}}' \
  '{"method":"item/started","params":{"threadId":"fixture","turnId":"T","item":{"type":"fileChange","id":"I","changes":[{"path":"Number.swift","kind":{"type":"update"},"diff":"@@ -1 +1 @@\n-let number = 7\n+let number = 8"}]}}}' \
  '{"id":8,"method":"item/fileChange/requestApproval","params":{"threadId":"fixture","turnId":"T","itemId":"I"}}'
IFS= read -r -t 12 decision
case "$decision" in
  *'"accept"'*) test "$(cat Number.swift)" = 'let number = 7'
      printf 'let number = 8\n' > Number.swift
      reply=accepted ;;
  *'"decline"'*) reply=declined ;;
  *) exit 1 ;;
esac
printf '{"method":"item/agentMessage/delta","params":{"threadId":"fixture","delta":"%s"}}\n' "$reply"
printf '%s\n' '{"method":"turn/completed","params":{"threadId":"fixture","turn":{"status":"completed"}}}'
