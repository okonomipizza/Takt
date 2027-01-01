---
name: takt-reader
description: Codex、Pi、その他のエージェントの横に Takt でコード、図解、差分を開くとき、または利用者が Takt の選択箇所について質問したときに使う。
---

Pi 拡張ではツール名に takt_ を付ける（例 takt_open_view、takt_show_diagram）。MCP ではクライアントが公開した同名のツールを使う。会話 ID はクライアント側で決まり、引数には含めない。

表示要求には対象ワークスペースを確認し open_view を呼ぶ。「ここ」への質問は画面を変えず get_selection を先に呼び、拒否・古い版・会話不一致なら推測しない。lines は1始まりの両端を含む範囲。選択本文は送られない。作業ホストの同じファイルと内容版を確認する。

show_code は path と line、必要なら end を指定。show_diff は HEAD と比較する既存ファイルの path を指定。resolve_symbol は Go の path、line、column（1始まりのバイト列）を渡す。意味による探索は自身でコードを調査し、確認した根拠を show_code で開く。
新しい図は[描画仕様](../takt-diagrams/references/contract.md)に沿ってトップレベルに pattern を明記し、必要なノードに group、symbol、tone を付ける。


show_diagram の diagram 引数には次の形式を JSON 文字列として渡す。相対パス、行を確認してから図を作る。ノードにコード本文や秘密情報を含めない。
```json
{"schemaVersion":1,"type":"artifact","format":"diagram","pattern":"dataflow","id":"flow","title":"処理の流れ","content":{"nodes":[{"id":"start","label":"開始","file":"main.go","line":3},{"id":"finish","label":"完了"}],"edges":[{"from":"start","to":"finish","label":"成功"}]}}
```
修正は元の diagramId を parent に渡す。履歴 UUID は get_view_state で確認する。タイムアウト時は二重作成を避けるため先に状態を確認する。

When a display result contains `deferred: true`, tell the user it is pending in Takt. Do not retry, assume it is visible, or change the active selection. Keep the returned diagram ID for revisions.
