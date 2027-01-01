# 永続化とデータ構造

[索引](../README.md) ／ 設計基準 v1.0

## 正本と保存先

|データ|正本・保存先|
|---|---|
|Takt の関係・履歴|Mac の ~/Library/Application Support/Takt/takt.sqlite|
|画像、図解、HTML、添付|同階層の Assets/。内容の識別値ごとに重複を除く|
|ユーザー設定|Configuration/ の settings.json、keybindings.json、voice-commands.json、tourbox.json|
|一時的なウィンドウ位置|UserDefaults。Session ごとの復元状態は DB|
|認証情報|Keychain。DB には参照のみ。Rex や Harness の認証情報を複製しない|
|バックアップと移行|Backups/、Exports/。移行用の拡張子案は .taktbackup|
|再生成可能なデータ|~/Library/Caches/Takt/。リモートファイル、縮小画像、Git 表示、仮プレビュー|
|ソースコード・Git|各開発マシンの Workspace。Mac への複製を必須としない|
|実行状態|Rex と Harness。Takt は結び付けと最終確認結果を記録する|

生音声は保存しない。送信前の文字起こしと短期の操作履歴は原則メモリのみ。送信した指示と参照は会話として保存する。端末の全出力は既定で永続化しない。

## 論理スキーマ

SQLite3 を直接使用。DB の書き込みは単一の所有者が直列化し、Repository はトランザクション境界を共有する。外部キーを接続ごとに有効化し、WAL とスキーマ版を管理する。内部 ID は UUID、日時は UTC。外部サービスの ID を主キーにしない。以下は論理契約であり、実行用 DDL ではない。

|テーブル群|主要な列・関係|
|---|---|
|machines|id、kind、name、rex_host_id、label、last_connected_at。オンライン状態は都度判定|
|workspaces / workspace_settings|machine_id、root_path、name、default_agent_id、設定。マシンと正規化したルートの組で識別|
|sessions / session_view_states|workspace_id、title、active_conversation_id、active_branch_id、worktree_path。開いたファイル、範囲、スクロール位置、開閉、幅を復元|
|conversations|session_id、title、main_branch_id|
|branches|conversation_id、parent_branch_id、fork_point_message_id、head_message_id、purpose、title|
|messages|conversation_id、origin_branch_id、parent_message_id、role、status、agent_run_id、created_at、completed_at|
|content_blocks|message_id、position、type、text、artifact_version_id、payload_json、schema_version。発言内の順序を一意にする|
|context_references|message_id、対象種別、マシン、相対パス、行・列、版、選択抜粋、固定状態|
|conversation_merges|source_branch_id、destination_branch_id、両方の確定前 HEAD、strategy、merged_message_id、実行者|
|agent_profiles / agent_bindings|provider、model、credential_reference。分岐と Machine、外部 thread/session、Rex session/block を対応付ける|
|agent_runs / event_journal|binding_id、状態、開始・終了、最後のイベント位置。取得可能な外部イベント ID を実行単位で一意にする|
|tool_calls / approvals / usage_records|run_id、対象、結果、承認した範囲と時点、利用量の出所。秘密を除外する|
|terminal_bindings / command_history|session_id、Rex 参照、実行 ID、終了コード、必要な範囲の要約|
|artifacts / artifact_versions|session_id、title、current_version_id。各版に版番号、元発言、Git 版、asset_id|
|assets / asset_references|内容の識別値、形式、長さ、保存先、参照元。全参照がなくなるまで保持|
|knowledge_entries|workspace_id、本文、出典、承認状態。利用者が確認した項目だけを継続利用|
|trash / schema_migrations|対象、削除日時、復元期限、元の親。適用済みスキーマ版と適用日時|

## Fork と Merge の不変条件

1. 最初の発言は親なし。確定済み発言は原則不変。同じ会話内だけで親を参照し、循環を許さない。
2. Fork は新しい Branch の HEAD を分岐点に合わせる。過去の本文をコピーしない。新しい発言は現在の HEAD を親にする。
3. 履歴表示は HEAD から親をたどる。origin_branch_id だけで抽出しない。親の分岐を非表示にしても、子が読む共通履歴を残す。
4. Merge 時には両 HEAD を照合する。確認後に進んでいれば再プレビューする。合流先への新規発言、Merge 記録、HEAD 更新を一つのトランザクションにする。送信の再試行でも二重登録しない。
5. 例として A→B→C の B から D を分岐し、D の要約 E を親に戻した場合、親は A→B→C→E、子は A→B→D。E の出典に D を残す。Git の変更は発生しない。

## 保存・復元・削除

- 指示と承認は即時保存。回答中の下書きは初期値 500 ms ごとにまとめ、完了時に確定する。最後の未保存部分が失われ得るため、復帰時は外部履歴と照合する。
- Asset は一時ファイルへ書き、内容確認後に確定パスへ移し、DB に登録する。失敗した未参照ファイルは猶予後に回収する。参照切れは明示する。
- ゴミ箱は30日。親の論理削除は子の一覧にも反映する。復元時は名前とパスの競合を確認する。完全削除でも他分岐、保存版、ゴミ箱から参照されるデータを回収しない。Workspace の実ファイルや外部プロセスは操作しない。
- JSONL は版付き交換形式。先頭に形式版と出力範囲を記録し、各行に種別、ID、データを持たせる。バイナリは別添。読み込み前に参照、パス、版、重複を検査し、既存データを暗黙に置換しない。外部実行を再開しない。
- バックアップは SQLite の整合したスナップショット、参照 Asset、設定、目録を一組にする。稼働中の DB 本体だけをコピーしない。初期案は日次7世代。認証情報とキャッシュを除外し、会話やコード抜粋が含まれることを表示する。
- DB 更新前に退避する。移行失敗時は旧データを保全し、非対応の新しい DB を旧アプリで書き換えない。復元は一時領域で整合性検査後に切り替える。
- 任意の .takt/ は共有可能な非機密設定だけに使う。未信頼のプロジェクトから権限を拡張しない。複数 Mac の同期は保留。日本語全文検索は FTS5 の実機評価後に判断する。

### セッション交換形式 v1〜v3

UTF-8 の JSONL。1 ファイルに 1 セッションを収める。各行は type、id（UUID）、data（文字列から文字列への辞書）を持つ。任意参照の欠損は空文字列で表す。出力順は次の通り。

|type|data の項目|
|---|---|
|session|version（1、2、3）、scope（session）、active（選択中の枝）、title|
|branch|title、parent、head、fork。v3 の子には任意の purpose。親を先に記録|
|message|origin、parent、role、body、created。親を先に記録|
|merge|source、destination、sourceHead、destinationHead、message|

追加指示を含む場合は v2、目的付き分岐を含む場合は追加指示の有無にかかわらず v3 を出力する。branch_purposes は枝の ID を主キーに ask、explore、review、alternative のいずれかを保持する。旧データは未指定のまま扱う。目的は作成時の分類で、権限や作業ツリーの有無を表さない。取り込みでは未知の目的とメインへの目的指定を拒否する。

32 MiB、10 万レコード、分岐 128 階層まで。読み込み前に親子関係、各枝の最新メッセージ、分岐元の所属、合流の方向と重複を検証する。保存先は現在のワークスペースで、インポートは SQLite の単一トランザクションで実行する。

## 会話ツリーの表示状態

SQLite の branch_navigation は親の分岐 ID（branch、主キー）に対して、折り畳みフラグ（collapsed）と最後に訪問した直下の分岐 ID（child、任意）を持つ。親の完全削除時は行も削除し、子の完全削除時は参照だけを解除する。読み出しは現在のセッションの scope に限定し、実際の親子関係を検証する。

分岐移動と経路の記録は同じトランザクションで確定する。移動先の祖先だけを展開し、ほかの枝は開閉状態を保つ。旧 DB は初回の履歴読み出し時に空のテーブルを追加する。DB バックアップには含まれるが、会話の JSONL には含めない。

## 分岐ごとの宛先

branch_recipients は分岐 ID を主キーに Codex または Pi を保持する。行がなければローカルメモとして扱う。宛先の変更は、表示中の分岐・最新発言と変更前の宛先が一致するときだけ確定する。新しい分岐を作るトランザクションで親の設定を複製する。合流では親の設定を維持する。分岐を完全削除すると宛先も削除する。DB バックアップに含め、JSONL で取り込む会話の宛先はメモから始める。宛先を選ぶだけで音声や下書きは保存しない。

### プレビューの配色

visual_versions.tint は Preview の配色を保存する。既存テーブルは履歴を開くトランザクションで列を追加し、既存行を app にする。保存行がない場合は成果物の指定を初期値とする。更新前にコメント、角丸、配色を照合し、同じ発言・成果物を別画面で編集した際の上書きを防ぐ。

### 引用したプレビューの復元

draft_previews は draft_context の分岐 ID と引用位置に紐付けて発言 ID、成果物 ID、配色、角丸を記録し、引用の削除と同時に消去する。元のプレビュー本文は複製しない。旧版のテキストのみの引用は引き続きそのまま表示し、文字列から参照先を推測しない。

### 録音キーの退避

0.99.32 以降の .taktbackup は settings.recording に Takt の録音キー（0 でオフ、13〜19 で F13〜F19）と押すたびに切り替えるかどうかを保存する。復元画面で明示的に選択した場合だけ適用する。旧形式でこの項目がない場合は現在の設定を維持する。マイクの識別子、マイクや音声認識の許可、TourBox 側の割り当ては移行しない。

## ローカル Rex 端末の復元

0.100.25 以降、SQLite の local_terminals に local_spaces.id ごとに host、session、block を一組保存する。Rex から返った名前や端末出力は保存しない。ワークスペースの完全削除時に外部キーの CASCADE で削除する。同じワークスペース内の会話で共有し、バックアップ対象に含める。旧 DB はライブラリを開いた時にテーブルを追加し、初回接続後に記録する。保存済み端末の再照合に失敗した場合は明示的な更新まで切り替えない。再接続・手動更新と接続ガイドからの選択では、照合した端末で保存先を更新する。
