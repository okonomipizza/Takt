# Takt Reader 0.1 の互換形式

図のトップレベルに pattern を指定する。省略時は従来の一覧。ノードには任意で group（所属）、symbol（実装名）、tone（success / error / neutral）を付ける。配置と色は Reader が管理する。

- branch は一本道の後にラベル付きの2〜3分岐。sequence はイベント順に並べ、group で2〜4人の参加者を示す。
- architecture と compare は group で2〜3列に分類。impact は先頭を変更元、残りを2〜3グループにする。
- layers は group に層名を付ける。calls は呼び出し元から始まる木。dataflow と model は有向の経路、state は遷移を辺で示す。

show_diagram の diagram は以下のオブジェクトを一度だけ JSON 文字列にした値。parent は diagram の外側の引数。id は図作成側の短い識別子で、親指定に使う UUID はツールの返り値。ファイルの版はサーバーが取得する。

```json
{"schemaVersion":1,"type":"artifact","format":"diagram","pattern":"branch","id":"branch-skip","title":"最後の曲でスキップしたときの挙動","content":{"nodes":[{"id":"skip","label":"曲送り · skip()"},{"id":"check","label":"次の曲がある？ · popFirst()"},{"id":"next","label":"再生曲を更新"},{"id":"keep","label":"現在曲を維持"}],"edges":[{"from":"skip","to":"check","label":"キューを確認"},{"from":"check","to":"next","label":"あり"},{"from":"check","to":"keep","label":"なし"}]}}
```

この例は架空の概念図。実際のリンクを付ける場合は確認したノードに file、line、endLine を加える。file は対象ルートからの相対パス。行は1始まりで両端を含む。excerpt、コード本文、認証情報、絶対パスを送らない。図は UTF-8 で65536バイト以内、タイトル120文字以内、1〜40ノード、80辺以内。ID は64文字以内でノード間で一意、辺の両端は既存 ID。ノードラベルは500文字以内、辺ラベルは120文字以内。重複する同一方向の辺は一つのラベルにまとめる。

[全10パターンの互換 JSON](examples.json) は架空の音楽プレイヤーの例。配列から必要な id のオブジェクトを一つ選び、対象の実装に合わせて書き換える。配列全体を送信しない。
