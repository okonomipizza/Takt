# Companion の表示経路を再現する

検証専用。実プロジェクトや普段の CODEX_HOME は使わない。Mac で Takt のルートから実行する。Codex は起動時にネットワーク接続を試みる場合がある。モデルのターンは開始しない。

```sh
d=$(mktemp -d /private/tmp/taktcheck.XXXXXXXX)
mkdir -p "$d/fixture" "$d/home"
cp Tests/Companion/sample.txt "$d/fixture/sample.go"
echo 'module example.invalid/demo' > "$d/fixture/go.mod"
printf '[mcp_servers.takt_probe]\ncommand = "%s/probe"\n' "$d" > "$d/home/config.toml"
(echo 'import Foundation'; sed -n '/^struct LineIndex {/,/^}/p' Sources/Patch.swift) > "$d/LineIndex.swift"
swiftc -swift-version 6 -parse-as-library Sources/SourceReader.swift "$d/LineIndex.swift" Tests/Companion/Reader.swift -o "$d/reader"
(cd Server && nix-shell -p go --run "go build -o $d/probe ../Tests/Companion/probe.go && go build -o $d/takt-server .")
python3 Tests/Companion/check.py "$d" "$d/reader"
```

SSH 試験は次の手順。接続先の Codex が既に使えることを確認し、ホスト鍵検証は有効にする。

1. 接続先に mktemp -d /tmp/takt-probe.XXXXXXXX で専用領域を作成。以下ではその絶対パスを remote、接続先を host とする。
2. 上記の Go ビルドで出力先を別にし、Linux x86_64 向けなら nix-shell 内で CGO_ENABLED=0 GOOS=linux GOARCH=amd64 を export する。probe と takt-server、および fixture ディレクトリだけを専用領域に転送する。
3. 接続先に空の home を作成。上記と同じ形式の home/config.toml を、接続先の probe の絶対パスで作る。Mac の home は転送しない。
4. Mac で `python3 Tests/Companion/check.py "$remote" "$d/reader" ssh "$host"` を実行。必要に応じて ssh の直後に既存の接続を共有するオプションを加える。閲覧用ソケットの待機は45秒。
5. 接続先の fixture で `nix-shell -p go --run 'GOPROXY=off gopls definition sample.go:4:26 && GOPROXY=off gopls references sample.go:3:6'` を実行する。gopls が PATH にあることが前提。
6. 両方で threadId matched が3回、SourceReader selection restored が1回出ることを確認。試験終了後は両ホストの専用一時領域と試験用の接続を片付ける。

この検証では会話ごとの選択を Mac の検証プロセス内に保持する。固定した架空データ専用で、再起動後の復元、同時実行、切断後の再接続、実アプリへの登録は含まない。
