#!/bin/bash
# Isolated Pi RPC fixture for the APP_RESTART_TEST executable only.
set -eu
case " $* " in
  *" --provider ollama-cloud --model deepseek-fixture "*) mode=send ;;
  *" --provider "*|*" --model "*) exit 1 ;;
  *) mode=inspect ;;
esac
test "$1" = --mode && test "$2" = rpc
IFS= read -r -t 8 init
case "$init" in *'"type":"get_state"'*) ;; *) exit 1 ;; esac
printf '%s\n' '{"type":"response","id":"takt","command":"get_state","success":true,"data":{"model":{"provider":"ollama-cloud","id":"deepseek-fixture"}}}'
IFS= read -r -t 8 prompt
if test "$mode" = inspect; then
  case "$prompt" in *'"type":"get_available_models"'*) ;; *) exit 1 ;; esac
  printf '%s\n' '{"type":"response","id":"models","command":"get_available_models","success":true,"data":{"models":[{"provider":"ollama-cloud","id":"deepseek-fixture"}]}}'
  printf 'inspect\n' >> "$(dirname "$0")/fixture-inspections"
  exit 0
fi
printf 'start\n' >> "$(dirname "$0")/fixture-invocations"
case "$prompt" in *'"type":"prompt"'*) ;; *) exit 1 ;; esac
delta() {
  printf '{"type":"message_update","assistantMessageEvent":{"type":"text_delta","delta":"%s"}}\n' "$1"
}
case "$prompt" in
    *中断テスト*)
        delta '中断前の回答'
        IFS= read -r -t 10 unexpected || exit 0
        exit 1 ;;
    *この数字の意味を説明して*) ;;
    *) exit 1 ;;
esac
delta '曲を送るときの処理を、キューの状態ごとに確認しました。\n\n次の曲がある場合\n\nキューの先頭から次の曲を取り出して、再生中の曲を切り替えます。\n\n'
printf '%s\n' '{"type":"tool_execution_start","toolName":"bash","toolCallId":"failed-test","args":{"command":"swift test"}}' \
    '{"type":"tool_execution_end","toolName":"bash","toolCallId":"failed-test","isError":true,"result":{"content":[{"type":"text","text":"Fixture: queue failed"}]}}' \
    '{"type":"tool_execution_start","toolName":"bash","toolCallId":"recheck","args":{"command":"swift build"}}'
sleep 0.3
delta 'キューが空の場合\n\n次の曲があるときだけ切り替えるため、最後の曲では再生位置を維持します。'
IFS= read -r -t 8 extra
case "$extra" in *'"type":"steer"'*) ;; *) exit 1 ;; esac
case "$extra" in *変更前の挙動も確認して*) ;; *) exit 1 ;; esac
id=$(printf '%s' "$extra" | sed -E 's/.*"id":"([^"]+)".*/\1/')
printf '{"id":"%s","type":"response","command":"steer","success":true,"data":{"disposition":"queued"}}\n' "$id"
printf '%s\n' '{"type":"tool_execution_end","toolName":"bash","toolCallId":"recheck","isError":false,"result":{"content":[{"type":"text","text":"Fixture: build succeeded"}]}}'
delta '\n\n変更前は空のキューでも上書きしていました。'
printf '%s\n' '{"type":"agent_settled","aborted":false}'
