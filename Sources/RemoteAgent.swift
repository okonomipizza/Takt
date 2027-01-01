import Foundation
import CryptoKit

// Rex cp publishes complete files. An acknowledged frame never needs to be replayed.
let remoteAgentRelay = #"""
set -eu
umask 077
dir=$1
lease=90
lastContact=$SECONDS
cd -P "$2"
test "$PWD" = "$2"
shift 2
export PATH="$HOME/.local/bin:$HOME/.nix-profile/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"
mkdir "$dir"
child=
writer=
cleanup() {
  if test -n "$writer"; then
    kill "$writer" 2>/dev/null || true
    wait "$writer" 2>/dev/null || true
  fi
  if test -n "$child"; then kill "$child" 2>/dev/null || true; fi
  rm -f "$dir"/{in,out,frame,stage,stop,pulse} "$dir"/q[0-9]* "$dir"/ack[0-9]*
  rmdir "$dir" || true
}
trap cleanup EXIT
trap 'exit 1' HUP TERM INT
mkfifo "$dir/in"
exec 3<>"$dir/in"
: > "$dir/out"
"$@" <"$dir/in" >>"$dir/out" 2>/dev/null 3>&- &
child=$!
n=0
seq=0
offset=0
count=0
printf '0 ready\n' > "$dir/frame"
while ((SECONDS < 620)) && ! test -f "$dir/stop"; do
  if test -f "$dir/pulse"; then
    rm -f "$dir/pulse"
    lastContact=$SECONDS
  fi
  if ((SECONDS - lastContact >= lease)); then break; fi
  # Keep polling stop and output even if the CLI stops reading its stdin.
  # A single writer preserves the order of the complete JSON messages.
  if test -n "$writer" && ! kill -0 "$writer" 2>/dev/null; then
    if ! wait "$writer"; then
      writer=
      printf '%s inputError\n' "$seq" > "$dir/stage"
      mv "$dir/stage" "$dir/frame"
      while ((SECONDS < 620 && SECONDS - lastContact < lease)) && ! test -f "$dir/stop"; do sleep 0.15; done
      exit 1
    fi
    writer=
    rm -f "$dir/q$n"
    n=$((n+1))
  fi
  if test -z "$writer" && test -f "$dir/q$n"; then
    cat "$dir/q$n" >&3 &
    writer=$!
  fi
  if test -f "$dir/ack$seq"; then
    rm -f "$dir/ack$seq"
    offset=$((offset+count))
    count=0
    seq=$((seq+1))
  fi
  if ((count == 0)); then
    size=$(wc -c < "$dir/out")
    if ((size > 32000000)); then
      printf '%s limit\n' "$seq" > "$dir/stage"
      mv "$dir/stage" "$dir/frame"
    elif ((size > offset)); then
      count=$((size-offset))
      if ((count > 262144)); then count=262144; fi
      printf '%s data\n' "$seq" > "$dir/stage"
      tail -c "+$((offset+1))" "$dir/out" | head -c "$count" >> "$dir/stage"
      mv "$dir/stage" "$dir/frame"
    elif ! kill -0 "$child" 2>/dev/null; then
      printf '%s closed\n' "$seq" > "$dir/stage"
      mv "$dir/stage" "$dir/frame"
    fi
  fi
  sleep 0.15
done
"""#

extension Rex {
    // Structured cancellation stops renewal even when a review sheet is still open.
    func renewRelay(folder:RemoteFolder,initial:Snapshot,prefix:[String],spool:String,
                    marker:URL,interval:Duration = .seconds(20)) async {
        while !Task.isCancelled {
            do {
                try await Task.sleep(for:interval)
                try Task.checkCancellation()
                guard try remotePrefix(folder) == prefix,
                      try connectRemote(folder).sameTerminal(as:initial) else {return}
                try Task.checkCancellation()
                _ = try call(prefix+["cp",marker.path,":"+spool+"/pulse"])
            } catch is CancellationError {return}
            catch {continue}
        }
    }

    func askRemote(_ agent:Harness,folder:RemoteFolder,session:String,prompt:String?,ledger:RunLedger?,saveHost:String? = nil,previous:HarnessLink? = nil,selection:PiSelection = .standard,recovery:HarnessLink? = nil,
                   editing:Bool = false,review:@Sendable (EditReview) async throws -> Bool = {_ in false},
                   progress:@Sendable (String,ExecutionLog) async -> Void) async throws -> (text:String,turn:String) {
        guard saveHost == nil || saveHost == folder.server,
              previous == nil || previous?.host == saveHost,
              [previous,recovery].compactMap({$0}).allSatisfy({
                  $0.host == folder.server && $0.cwd.utf8.elementsEqual(folder.path.utf8)
              }) else {throw Failure("リモートの会話の保存先が変わりました。")}
        let initial = try connectRemote(folder)
        guard RemoteFolder.valid(folder.path),initial.session == session,
              !editing || (agent == .codex && prompt != nil && ledger != nil && recovery == nil) else {
            throw Failure("リモートの端末が変わりました。")
        }
        let prefix = try remotePrefix(folder)
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:temp,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer {try? fm.removeItem(at:temp)}
        let spool = "/tmp/takt-rpc-"+UUID().uuidString
        let command = agent == .codex ? ["codex","app-server","--listen","stdio://"] :
            ["pi"] + (try agent.piArguments(host:recovery?.host ?? saveHost,cwd:folder.path,previous:recovery ?? previous)) + selection.arguments
        func requireOriginalTerminal() throws {
            try Task.checkCancellation()
            guard try connectRemote(folder).sameTerminal(as:initial) else {
                throw Failure("実行開始時のリモート端末と一致しません。結果を確認してから接続し直してください。")
            }
            try Task.checkCancellation()
        }
        func transfer(_ args:[String]) throws {
            guard try remotePrefix(folder) == prefix else {throw Failure("リモート登録が変更されました。")}
            _ = try call(prefix+args)
        }
        func put(_ file:String,_ text:String = "") throws {
            let src = temp.appendingPathComponent("input")
            try text.write(to:src,atomically:true,encoding:.utf8)
            try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:src.path)
            try transfer(["cp",src.path,":"+spool+"/"+file])
        }
        let marker = temp.appendingPathComponent("pulse")
        try Data().write(to:marker)
        try requireOriginalTerminal()
        try transfer(["run","-s",session,"--shell=none","--focus=false","--json","--","/bin/bash","-c",remoteAgentRelay,"takt",spool,folder.path]+command)
        defer {try? put("stop")}
        async let _:Void = renewRelay(folder:folder,initial:initial,prefix:prefix,spool:spool,marker:marker)
        let frame = temp.appendingPathComponent("response")
        func read(_ url:URL,_ op:String)throws -> Data? {
            guard editing,try connectRemote(folder).sameTerminal(as:initial) else {throw Failure("リモート端末が変わりました。")}
            let value = try remoteRead(url,folder:folder,session:session,diff:false,reviewOperation:op)
            if op == "add" {
                guard value == "absent" else {throw Failure("追加先が使用されています。")}
                return nil
            }
            return Data(value.utf8)
        }
        var protocolState = AgentProtocol(agent,cwd:folder.path,prompt:prompt,editing:editing,remote:true,editFolder:editing ? folder:nil)
        protocolState.recovery = recovery
        protocolState.selection = selection
        protocolState.saveHost = saveHost
        protocolState.previous = previous
        var sent = 0, sequence = 0, total = 0, buffer = Data()
        let start = ContinuousClock.now
        var nextCheckpoint = start
        var dirty = false
        func send(_ lines:[String]) throws {
            guard !lines.isEmpty else {return}
            try requireOriginalTerminal()
            try put("q"+String(sent),lines.joined(separator:"\n")+"\n")
            sent += 1
        }
        while !protocolState.done {
            try await Task.sleep(for:.milliseconds(sent == 0 ? 250:450))
            try send(protocolState.nextInstruction(ledger))
            if dirty && ContinuousClock.now >= nextCheckpoint {
                try ledger?.checkpoint(protocolState.answer)
                nextCheckpoint = ContinuousClock.now.advanced(by:.milliseconds(500))
                dirty = false
            }
            let now = ContinuousClock.now
            guard now < start.advanced(by:.seconds(prompt == nil ? 30:600)) else {throw Failure("リモート応答の期限を過ぎました。結果は未確認です。")}
            do {try transfer(["cp",":"+spool+"/frame",frame.path])}
            catch {
                if sent == 0 && now < start.advanced(by:.seconds(5)) {continue}
                throw error
            }
            let data = try Data(contentsOf:frame)
            guard data.count <= 262200,let split = data.firstIndex(of:10) else {throw Failure("リモート応答が不正です。")}
            let header = String(decoding:data[..<split],as:UTF8.self).split(separator:" ")
            guard header.count == 2,let received = Int(header[0]),received <= sequence else {throw Failure("リモート応答が欠落しました。")}
            if received < sequence {continue}
            if header[1] == "inputError" {throw Failure("リモート CLI への入力に失敗しました。送信結果は未確認です。")}
            if header[1] == "closed" {throw Failure("リモートの CLI が終了しました。インストールと認証を確認してください。")}
            if header[1] == "limit" {throw Failure("リモート応答が上限を超えました。")}
            if sent == 0 {try send([agent.handshake])}
            if header[1] == "ready" {continue}
            guard header[1] == "data" else {throw Failure("リモート応答を認識できません。")}
            total += data.count
            guard total <= 32_000_000 else {throw Failure("応答が上限を超えました。")}
            buffer.append(data[(split+1)...])
            let before = protocolState.answer
            while let end = buffer.firstIndex(of:10) {
                let line = Data(buffer[..<end])
                buffer.removeSubrange(...end)
                if !line.isEmpty {
                    let outputs = try protocolState.receive(line,ledger:ledger,read:read)
                    try protocolState.checkpointTurn(ledger)
                    try send(outputs)
                    if let change = protocolState.pending {
                        guard let ledger,change.remote == folder else {throw Failure("承認対象の接続先が一致しません。")}
                        await progress(protocolState.answer,protocolState.log)
                        try ledger.checkpoint(protocolState.answer)
                        try ledger.request(change)
                        let allowed = try await review(change)
                        try Task.checkCancellation()
                        guard ContinuousClock.now < start.advanced(by:.seconds(600)),
                              try connectRemote(folder).sameTerminal(as:initial) else {throw Failure("承認期限または端末が変わりました。")}
                        let decision = try protocolState.resolve(change.id,allow:allowed,ledger:ledger,read:read)
                        try send([decision])
                    }
                }
            }
            if before != protocolState.answer {dirty = true}
            await progress(protocolState.answer,protocolState.log)
            if !protocolState.done {try put("ack"+String(sequence))}
            sequence += 1
        }
        guard prompt == nil || !protocolState.answer.isEmpty else {throw Failure("リモートの回答が空です。")}
        try requireOriginalTerminal()
        try protocolState.saveLink(ledger)
        return (protocolState.answer,protocolState.turn)
    }
}

extension Rex {
    func publishQuotedEdit(_ file:EditReview.File,output:Data,folder:RemoteFolder,destination:Snapshot)throws {
        try folder.check(file.url.path)
        guard let original = file.original,file.operation == "update",WorkspacePath.allows(file.id),
              file.url.path.utf8.elementsEqual((folder.path+"/"+file.id).utf8),
              destination.host == folder.server else {throw Failure("更新先を確認できません。")}
        func digest(_ data:Data)->String {
            SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
        }
        let fm = FileManager.default
        let token = "takt-rpc-"+UUID().uuidString
        let local = fm.temporaryDirectory.appendingPathComponent(token)
        try fm.createDirectory(at:local,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer {try? fm.removeItem(at:local)}
        let src = local.appendingPathComponent("after")
        try output.write(to:src)
        let spool = "/tmp/"+token
        let prefix = try remotePrefix(folder)
        let run = ["run","-s",destination.session,"--shell=none","--focus=false","--wait","--json","--","/bin/sh","-c"]
        func checked(_ args:[String])throws {
            try Task.checkCancellation()
            guard try connectRemote(folder).sameTerminal(as:destination),try remotePrefix(folder) == prefix else {
                throw Failure("転送先が変わりました。")
            }
            try Task.checkCancellation()
            _ = try call(prefix+args)
        }
        try checked(run+[#"(umask 077; mkdir "$1")"#,"takt",spool])
        defer {
            if (try? connectRemote(folder))?.sameTerminal(as:destination) == true,(try? remotePrefix(folder)) == prefix {
                _ = try? call(prefix+run+[#"/bin/rm -f "$1/after" && rmdir "$1""#,"takt",spool])
            }
        }
        try checked(["cp",src.path,":"+spool+"/after"])
        let script = #"""
        set -eu
        umask 077
        PATH=/usr/bin:/bin
        cd -P "$1"
        test "$PWD" = "$1"
        parent=$(dirname "$2")
        cd -P "$parent"
        test "$PWD" = "$parent"
        target="./${2##*/}"
        verify() {
          test ! -L "$1"
          test "$(find "$1" -prune -type f -links 1 -user "$(id -un)" -print)" = "$1"
          if command -v sha256sum >/dev/null; then sum=$(sha256sum < "$1"); else sum=$(shasum -a 256 < "$1"); fi
          test "${sum%% *}" = "$2"
        }
        verify "$target" "$4"
        verify "$3" "$5"
        tmp=$(mktemp ./.takt-edit.XXXXXXXX)
        trap 'rm -f "$tmp"' EXIT
        cp -p "$target" "$tmp"
        cat "$3" > "$tmp"
        verify "$tmp" "$5"
        verify "$target" "$4"
        mv -f "$tmp" "$target"
        """#
        try checked(run+[script,"takt",folder.path,file.url.path,spool+"/after",digest(original),digest(output)])
        guard try connectRemote(folder).sameTerminal(as:destination),
              try remoteRead(file.url,folder:folder,session:destination.session,diff:false,reviewOperation:"update").utf8.elementsEqual(output)
        else {throw Failure("適用結果は未確認です。再送せず差分を確認してください。")}
    }
}
