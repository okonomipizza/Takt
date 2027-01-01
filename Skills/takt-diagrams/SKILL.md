---
name: takt-diagrams
description: Takt Reader に開発用の図解を作成・修正する。コードの処理、通信、構成、状態、データ、呼び出し、責務、差分、モデル、影響範囲を図からコードへ辿りたい場合に使う。単にファイルを開く場合は対象外。
---

Pi 拡張ではツール名に takt_ を付ける（例 takt_open_view、takt_show_diagram）。MCP ではクライアントが公開した同名のツールを使う。会話 ID はクライアント側で決まり、引数には含めない。


# Takt の図解

新しい図は[描画仕様](references/contract.md)に沿ってトップレベルに pattern を明記し、必要なノードに group、symbol、tone を付ける。

質問が複数ある場合は、最初に答える問いを一つ選ぶ。図のタイトルは「なぜ空のキューで停止するか」のように判断できる具体的な問いか、対象と範囲を示す短い句にする。

[10種類の構成と部品](references/patterns.md)から、利用者が求める読み方を選ぶ。どれを選んでも同じ対象は同じ名前で呼ぶ。絵の上に載せる短い日本語と実装上のシンボルを分ける。

1. 対象の作業ホスト、ルートと版を照合。実コードから入口、分岐、出口を探し、ファイルと行を確認する。調査中の仮説や将来案にはその旨を明記し、実装済みの線と混ぜない。
2. [送信形式](references/contract.md)の範囲で図を組み立てる。主経路から読み順にノードを並べ、辺のラベルに条件や動作を書く。コードのあるノードはクリック先を付ける。リンクのない概念ノードに架空のパスを割り当てない。
3. Takt の show_diagram に送る。修正なら対象の UUID を確認し parent に渡す。新規か修正か曖昧なら既存図を上書きしない。応答で diagramId を確認する。通信失敗時は get_view_state で登録状況を照合してから再送を判断する。
4. 応答では図から分かることと最初に選ぶノードを短く伝える。ツールが未接続なら未表示と明記し、必要に応じて互換 JSON を返す。会話への埋め込みや追加の推論 API は使わない。

When a display result contains `deferred: true`, tell the user it is pending in Takt. Do not retry, assume it is visible, or change the active selection. Keep the returned diagram ID for revisions.
