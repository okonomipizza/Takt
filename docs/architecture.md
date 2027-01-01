# 責務と通信経路

> 接続方式は [Takt Server 移行設計](server.md) を優先する。以下の Rex 関連の記述は旧方式の仕様・検証記録。

[索引](../README.md) ／ 設計基準 v1.0

## 境界

|担当|所有する処理|委ねる処理|
|---|---|---|
|Takt|GUI、音声の入力先、選択、操作、履歴、承認、描画|実装・要約・図の生成は Harness|
|Codex / Pi|調査、コード編集、実行、解説、要約、Artifact 生成と修正|画面の操作は Takt に要求|
|Jev|任意の意図分類、意味・品質評価|実行、権限判断、構文検証は Takt|
|Takt Server|リモート実行、端末、ファイル転送、実行の復元|会話履歴と表示状態は Takt|
|Apple Speech|音声の文字起こし|指示の送信先と実行は Takt|

Takt はコーディングループを持たない。Pi の接続先として Ollama Cloud と DeepSeek を検証する。特定モデルに依存した形式を永続化の前提にしない。

## 実装の境界

Swift 6 / SwiftUI / AppKit / Swift Concurrency を基本とする。UI の状態変更は MainActor で行い、通信、描画準備、SQLite の書き込みを分離する。

```text
GUI・トラックパッド・ショートカット・確定した音声
  → Command Registry → 対象照合・承認
      ├─ UI / Workspace / SQLite
      └─ CodingHarness → ExecutionProvider（ローカル / SSH 経由の Takt Server）
           ├─ Codex App Server
           └─ Pi RPC
Harness のイベント → 永続化 → 会話・実行状態・Artifact 表示
```

- Command Registry は操作 ID、入力型、対象、必要権限、確認条件、キャンセル可否を定義する。自由文をシェルへ直接渡さない。
- ExecutionProvider は接続、セッション列挙、ブロック起動、終了確認、ファイル取得、転送を提供する。ホスト、セッション、ブロックを明示し、フォーカス中の端末を暗黙に選ばない。
- CodingHarness は起動、再開、指示、イベント、割り込みを共通化し、Fork、Steer、承認などは接続時に対応可否を判定する。未対応の Steer は送信待ちとして表示する。
- Agent 実行は待機、実行中、承認待ち、完了、失敗、中断、状態不明を区別する。切断だけで失敗や完了と判断しない。

## Rex 経由での通信案

1. Machine に登録した Rex の接続先を解決する。ローカルも同じ入口を使う。Rex がなければ導入案内を表示し、既存の履歴は閲覧可能にする。
2. session.view で対象を探し、terminal.pwd と list_dir を利用する。シェルが最後に報告した場所とプロジェクトルートを区別する。Git ルート検出または手動選択で確定する。
3. サーバーを選ぶ -S と、現在のセッション内で別ホストに実行する run --host を区別する。どちらで接続しているか不明な場合はホストを検証してから実行する。
4. Codex は Rex で app-server を起動し、専用 Unix ソケットと Rex Forward を経由する WebSocket / JSON-RPC を第一候補とする。実際のクライアント互換性は未検証。
5. Pi は --mode rpc の標準入出力を利用する。端末の画面キャプチャを RPC の代替にしない。Rex の機能だけで分離できない場合は、対象マシン上の小さな中継プロセスを別途検証する。公開待受は設けない。
6. 端末の実行は run --wait、出力表示は capture とイベントを使い分ける。Rex の接続エラーと子プロセスの終了コードを区別する。

Skill は Agent への出力指示であり、通信路を作る機能はない。リモートから Mac の MCP に接続する仕組みは設けない。

## 再接続

切断時は送信を保留し、接続先 → 外部セッション → 実行 ID → 最後に保存したイベントの順に照合する。転送が復帰しても通信を張り直す。再取得できたイベントを重複排除し、欠落を表示する。実行結果が不明な編集やコマンドは自動再送しない。

復元できない場合は保存済み会話を閲覧可能にし、利用者が選んだ情報から新しい実行を開始する。元の Agent 内部状態の完全復元やスリープ中の継続動作は検証完了まで保証しない。

## 参考仕様

[Codex App Server](https://learn.chatgpt.com/docs/app-server) ・ [Pi RPC](https://github.com/badlogic/pi-mono/blob/main/packages/coding-agent/docs/rpc.md) ・ [Rex](https://www.superlogical.com/rex/docs)。実装時は導入版のヘルプと実際の API を照合する。
