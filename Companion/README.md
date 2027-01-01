# Takt Reader 0.1 技術検証版

Mac で bash Companion/build.sh を実行するとリポジトリの親に TaktReader.app ができる。既存 Takt から独立し、保存先は ~/Library/Application Support/TaktReader/reader.sqlite。

## Mac

アプリを開き「フォルダを選択」で信頼する作業ツリーを指定する。サイドバーから手動で閲覧可能。初回のみ、対象フォルダの .codex/config.toml に次の設定を追加する。アプリ、プロジェクト、ホームのパスは実環境の絶対パスに置き換える。既に登録済みの場合は追加不要。

```toml
[mcp_servers.takt]
command = "/Applications/TaktReader.app/Contents/MacOS/takt-companion-server"
args = ["mcp", "/Users/dev/project", "/Users/dev/Library/Application Support/TaktReader/ipc/view.sock"]
```

Codex で対象プロジェクトを再度開き、Takt の show_code を指定して相対パスと行番号を依頼する。Skills/takt-reader は任意。利用を終了するときは追加した設定と Skill のみ解除する。試験中は1ウィンドウ、1ワークスペースで使用する。

## Linux ホスト

Mac の「ワークスペース」→「＋」→「SSH で接続…」で SSH 設定の別名または user@host を入力する。接続先のホームからフォルダを辿り「ここをルートに設定」を押す。上矢印で親へ、家のボタンでホームへ戻る。マシン横の「＋」で直接フォルダ一覧を開く。新規作成は一覧下部の「新規フォルダ」から行う。SSH 先では選択中のディレクトリに1階層だけ作成する。同名の項目は上書きしない。旧版の未設定項目は引き続き指定可能。左ペイン内のトラックパッド操作は右スワイプで一覧に戻り、左スワイプで現在のファイラーへ進む。フォルダ選択と viewer は同じ宛先の OpenSSH 接続をアプリ内で共有する。Mac 側のプロジェクトへ移動しても接続を保持し、アプリ終了時に閉じる。切断やアプリ再起動後は再認証が必要になる。保存済みプロジェクトはマシン別に表示される。ポート指定は ~/.ssh/config の別名を使用。既知のホスト鍵と非対話の鍵認証が必要。ハードウェアキーの本人確認は通常どおり行う。パスワード入力は未対応。

接続先の CPU に合った Go バイナリをユーザー専用の ~/.local/bin/takt-reader に用意する。SSH 接続ごとに viewer を起動し、切替時に終了する。公開ポートや常駐サービスは不要。成功した接続先とルートは Mac の設定に保存し、起動時に保存済みの全マシンへ宛先ごとに1本ずつ SSH 接続を開始する。ワークスペース選択とは独立して接続を維持する。接続が完了するとリングは消える。マシン名の右クリックから「SSH 接続を一時停止」を選べる。ファイル一覧の更新はワークスペースの右クリックから行う。SSH が切れると、名前が赤く明滅し、2秒後から最大60秒間隔で再試行する。左のリング中央の一時停止で試行を中止し、再生で即時再開する。接続の復旧時には現在開いているワークスペースだけを再度開く。認証にセキュリティキーが必要な場合は再度タッチする。SSH 自体が正常で viewer だけが終了した場合は再接続ボタンを使用する。

Linux x86_64 用ビルドは Takt ルートから実行する。

```sh
(cd Server && nix-shell -p go --run 'CGO_ENABLED=0 GOARCH=amd64 GOOS=linux go build -o ../../takt-reader-linux-amd64 .')
```

作業ホストの対応するプロジェクト設定例

```toml
[mcp_servers.takt]
command = "/home/dev/.local/bin/takt-reader"
args = ["mcp", "/home/dev/project", "/home/dev/.local/state/takt-reader/view.sock"]
```

## 並べて読む

| 操作 | 結果 |
|---|---|
| ⌘F、⌘G、⇧⌘G | 本文の検索、次の一致、前の一致 |
| ⌃G、⇧⌘O | 行へ移動、Go・Swift・Zig の宣言へ移動 |
| ⌘P、⇧⌘F | ワークスペースのファイル名検索、本文検索 |
| ⌘[、⌘] | 閲覧履歴を戻る、進む |
| Go の識別子を ⌘クリック、⌥クリック | 定義へ移動、移動前に抜粋を確認 |
| 図のノードをクリック、ダブルクリック | 抜粋を表示、コードへ移動 |

検索は作業ホスト上で実行する。最大1万項目、本文合計32 MiB、5秒、結果100件で打ち切る。上限や読めないファイルがある場合は部分結果と表示する。保護対象やリンクは検索対象外。Go の定義には作業ホストの gopls と Go が必要。Go が PATH にない場合はホームから nix-shell -p go で実行場所を確認する。古い接続先で検索や定義が利用できない場合はホスト側のバイナリを更新して再接続する。

Git の Diff は HEAD と作業ツリーを比較する。新規・削除・改名を含む。通常表示で変更箇所を辿り、拡大ボタンで左右比較、Esc で通常表示に戻る。差分だけでは構文の前後関係が欠けることがある。

追従メニューの Auto は手動操作後8秒間と範囲選択中に新しい表示を保留する。Pin は明示的に開くまで保留し、Follow はすぐに開く。一時保留は20件までで、接続が切れると一覧から消える。図は会話ごとに保存し、追従メニューの「会話の閲覧履歴」からも辿れる。保留を扱うには Pi 拡張と作業ホストの MCP も更新する。

本文のコピーと選択範囲の共有は別の操作。共有した会話から取得できるのはパス、行範囲と版。範囲を変えたときやファイル変更を検知したときに共有を解除する。

## 回帰試験

```sh
bash Companion/build.sh
bash Companion/build.sh --sessions
python3 Tests/Companion/integration.py --agents
python3 Tests/Companion/integration.py --codex
bash Tests/Companion/diagrams.sh
(cd Server && nix-shell -p go --run 'go test -race ./... && go vet ./...')
```

## 図解ライブラリ

エージェントは [10種類のテンプレート](../Skills/takt-diagrams/references/examples.json) を参照して図を作成する。Reader の「図解」タブでは生成された図とその履歴を閲覧できる。MCP で送る図の配置は [pattern の仕様](../Skills/takt-diagrams/references/contract.md) を参照。リポジトリ直下で `bash Companion/build.sh --diagrams` を実行すると描画を検証できる。

## コードの色分け

Reader のビルドでは Nix の tree-sitter.src と tree-sitter-grammars の各ソースを使う。Swift 側の外部パッケージは不要。構文解析器は静的にリンクし、各文法の highlights.scm とライセンスをアプリに同梱する。SSH 側での追加設定は不要。

Zig と ZON（Zig 文法）、Go、Swift、JavaScript、TypeScript、TSX、Python、Rust、Nix、C、C++ を Mac 上で UTF-16 の位置を保って解析する。条件付きの一部のクエリは省略する。未対応の文法や解析上限（UTF-16 で 1,048,576 単位）を超える場合は、既存の色分け規則があればそれを使う。Diff の追加・削除色は維持する。

## Pi と汎用 MCP

[Pi の導入とオフライン操作](Pi/README.md)。Pi はワークスペース側の viewer と直接通信する。Codex、Pi、ほかの MCP クライアントで同じ図解仕様とコード表示を使う。会話の切替は open_view または表示操作で行う。選択取得で別の会話には移動しない。

汎用クライアントは上記の MCP 設定と同じ実行ファイルを標準入出力で起動する。コマンド引数は次の順。角括弧の部分は省略できる。

```text
mcp <workspace-root> <viewer-socket> [client-name [session-id]]
```

- Codex の既存設定と会話履歴はそのまま使用できる。
- 他のクライアントでは固有の client-name を推奨。省略時は初期化で受け取る clientInfo.name を使う。起動引数の session-id はプロセスをその会話に固定する。
- 複数会話を1プロセスで扱う場合は session-id を固定せず、各 tools/call の params._meta に takt.dev/sessionId、sessionId、threadId のいずれかを渡す。モデルのツール引数には含めない。
- ID を渡せない場合は会話ごとに専用の MCP プロセスを起動する。履歴の単位はプロセスとなり、再起動時に新しい履歴となる。会話間でこのプロセスを共用しない。
- 同じ OS ユーザーの信頼できるクライアントに限定する。ID は表示と履歴の区別に使い、アクセス認証には使わない。SSH 先で新しい汎用 MCP 引数を使う場合はホスト側も最新版に更新する。
