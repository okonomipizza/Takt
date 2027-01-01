import Foundation

struct RexHost:Decodable,Identifiable,Hashable,Sendable {
    let id,label:String
    var usable:Bool {
        !id.isEmpty && !label.isEmpty && !label.hasPrefix("-") &&
        label.rangeOfCharacter(from:CharacterSet(charactersIn:":/").union(.controlCharacters)) == nil
    }
}
struct RemoteFolder:Codable,Equatable,Sendable {
    let registration,server,label,path:String
    var terminal:Terminal? = nil
    struct Terminal:Codable,Equatable,Sendable {
        let session,block:String
    }
    var key:String {
        "rex:"+Data(registration.utf8).base64EncodedString()+":"+Data(server.utf8).base64EncodedString()+":"+path
    }
    static func valid(_ path:String)->Bool {
        path.hasPrefix("/") && path != "/" && path.rangeOfCharacter(from:.controlCharacters) == nil &&
        !path.dropFirst().components(separatedBy:"/").contains(where:{$0.isEmpty || $0==".." || $0=="."})
    }
    static func parent(of path:String) -> String? {
        guard valid(path),let slash = path.lastIndex(of:"/"),slash != path.startIndex else {return nil}
        return String(path[..<slash])
    }
    func check(_ target:String)throws {
        guard Self.valid(target),target.utf8.elementsEqual(path.utf8) || target.utf8.starts(with:(path+"/").utf8) else {throw Failure("リモートの対象範囲外です。")}
    }
}
struct RemoteTerminal:Identifiable,Sendable {
    let session,block,title,path:String
    var id:String {block}
}
struct RemoteServer:Sendable {
    let host:RexHost
    let server:String
    let terminals:[RemoteTerminal]
    let sessions:[Session]
    var routeSummary:String {
        "サーバー照合済み · "+String(sessions.count)+" セッション · "+String(terminals.count)+" 端末"
    }
    func resolve(_ folder:RemoteFolder)throws -> RemoteTerminal {
        guard folder.server == server,folder.registration == host.id else {throw Failure("登録先が変わりました。")}
        if let wanted = folder.terminal {
            guard let terminal = terminals.first(where:{$0.session == wanted.session && $0.block == wanted.block})
            else {throw Failure("選択した端末が閉じています。接続ガイドで同じフォルダと新しい端末を選び直してください。")}
            return terminal
        }
        let matches = terminals.filter{$0.path.utf8.elementsEqual(folder.path.utf8)}
        if matches.count == 1 {return matches[0]}
        throw Failure("端末を特定できません。接続ガイドで使用する端末を選択してください。")
    }
}

struct RemotePickerRoute {
    private(set) var serverID:String?
    private(set) var terminal:RemoteFolder.Terminal?
    var path = ""
    mutating func select(_ item:RemoteTerminal) {
        terminal = .init(session:item.session,block:item.block)
        path = item.path
    }
    mutating func update(_ server:RemoteServer)throws -> String {
        guard serverID == nil || serverID == server.server else {
            throw Failure("サーバーが変わりました。接続先を選び直してください。")
        }
        let first = serverID == nil
        serverID = server.server
        if let terminal {
            if server.terminals.contains(where:{$0.session == terminal.session && $0.block == terminal.block}) {
                return ""
            }
            self.terminal = nil
            path = ""
            return "選択していた端末が見つかりません。使用する端末を選び直してください。"
        }
        if first,server.terminals.count == 1,let only = server.terminals.first {select(only)}
        return ""
    }
}

enum HostDiagnosis:String,Sendable {
    case reachable,identity,ssh,unreachable,down,unknown
    var message:String {
        switch self {
        case .reachable: "Rex サーバーから応答がありました。端末と作業場所は「リモートを選ぶ」で確認してください。"
        case .identity: "応答したマシンに関する注意があります。Rex で登録先と接続先が一致するか確認してください。"
        case .ssh: "Rex CLI の SSH 認証が拒否されました。Rex の登録先と SSH の認証設定を確認してください。アプリで開いている接続の状態は未確認です。"
        case .unreachable: "この Mac から到達できません。ネットワークと接続先を確認してください。"
        case .down: "マシンは応答しましたが、Rex サーバーを確認できません。"
        case .unknown: "Rex の接続状態を判定できませんでした。"
        }
    }
    static func parse(_ data:Data,for host:RexHost)throws ->Self {
        struct Reply:Decodable {
            struct Row:Decodable {let id,label,status:String;let detail:String?}
            let hosts:[Row]
        }
        guard let rows = try? JSONDecoder().decode(Reply.self,from:data).hosts,
              rows.count == 1,let row = rows.first,row.id == host.id,row.label == host.label else {
            throw Failure("診断結果と登録先が一致しません。再検出してください。")
        }
        let detail = row.detail?.lowercased() ?? ""
        switch row.status {
        case "reachable":return detail.isEmpty ? .reachable:.identity
        case "down":return .down
        case "unreachable_from_here":
            return sshDenied(detail) ? .ssh:.unreachable
        default:return .unknown
        }
    }
    static func sshDenied(_ text:String)->Bool {
        (text.contains("ssh:") || text.contains("publickey")) &&
        (text.contains("permission denied") || text.contains("authentication failed"))
    }
}

enum RemoteIssue {
    static func describe(_ error:Error)->String {
        let text = error.localizedDescription.lowercased()
        if HostDiagnosis.sshDenied(text) {return HostDiagnosis.ssh.message}
        if ["permission denied","authentication failed","access denied"].contains(where:text.contains) {
            return "Rex CLI の接続が拒否されました。Rex で登録先と認証設定を確認してください。"
        }
        if ["deadline exceeded","timed out","timeout"].contains(where:text.contains) {
            return "Rex CLI の接続がタイムアウトしました。接続先とネットワークを確認してください。"
        }
        if text.contains("no route to host") || text.contains("network is unreachable") {
            return "接続先に到達できません。ネットワークを確認してください。"
        }
        if text.contains("connection refused") {
            return "接続先が応答を拒否しました。Rex のサーバー状態を確認してください。"
        }
        return "Rex CLI でリモートサーバーの情報を取得できません。"
    }
}
extension Rex {
    func hosts() throws -> [RexHost] {
        if nativeLocal {return []}
        struct Index:Decodable {
            struct Row:Decodable {let host:RexHost}
            let hosts:[Row]?
        }
        return try JSONDecoder().decode(Index.self,from:call(["hosts","--json"])).hosts?.map(\.host) ?? []
    }
    func diagnoseHost(_ host:RexHost)throws ->HostDiagnosis {
        let matches = try hosts().filter{$0.label.caseInsensitiveCompare(host.label) == .orderedSame}
        guard host.usable,matches == [host] else {throw Failure("Rex の登録先を一意に確認できません。再検出してください。")}
        try Task.checkCancellation()
        let data:Data
        do {data = try call(["hosts","check",host.label,"--json"])}
        catch {throw Failure(RemoteIssue.describe(error))}
        return try HostDiagnosis.parse(data,for:host)
    }
    private func remoteQuery<T:Decodable>(_ type:T.Type,_ args:[String],stage:String)throws -> T {
        do {return try JSONDecoder().decode(type,from:call(args))}
        catch is DecodingError {throw Failure(stage+" · Rex の応答形式を確認できません。")}
        catch {throw Failure(stage+" · "+RemoteIssue.describe(error))}
    }
    private func verifiedServer(_ prefix:[String],expected:String?)throws -> String {
        struct Status:Decodable {let host_id:String}
        let args = ["api","call","server.status"]
        let local = try remoteQuery(Status.self,args,stage:"ローカル照合").host_id
        guard !local.isEmpty,local != expected else {throw Failure("ローカルとリモートを区別できません。")}
        let server = try remoteQuery(Status.self,prefix+args,stage:"サーバー照合").host_id
        guard !server.isEmpty,server != local,expected == nil || expected == server else {
            throw Failure("Rex サーバーの識別子が一致しません。")
        }
        return server
    }
    func remote(_ host:RexHost,expected:String? = nil) throws -> RemoteServer {
        try inspectRemote(host,registered:hosts(),expected:expected,includePaths:true)
    }

    private func inspectRemote(_ host:RexHost,registered:[RexHost],expected:String?,includePaths:Bool) throws -> RemoteServer {
        struct Sessions:Decodable {let sessions:[Session]?}
        struct Blocks:Decodable {
            struct Block:Decodable {let block_id,host_id,creator_name:String?}
            let blocks:[Block]?
        }
        struct WorkingDirectory:Decodable {let pwd:String}
        guard host.usable, registered.filter({$0.id == host.id}) == [host],registered.filter({$0.label == host.label}).count == 1 else {
            throw Failure("Rex の登録先を再確認してください。")
        }
        let prefix = ["-S",host.label]
        let decoder = JSONDecoder()
        let server = try verifiedServer(prefix,expected:expected)
        let sessions = try remoteQuery(Sessions.self,prefix+["ls","--json"],stage:"セッション一覧").sessions ?? []
        guard !sessions.isEmpty else {throw Failure("サーバー照合済み · セッションがありません。接続先の Rex でタブを開いてください。")}
        guard Set(sessions.map(\.id)).count == sessions.count, sessions.allSatisfy({!$0.id.isEmpty}) else {
            throw Failure("Rex のセッションを一意に識別できません。")
        }
        var candidates:[(session:Session,id:String)] = []
        var seen = Set<String>()
        for s in sessions {
            try Task.checkCancellation()
            let blocks = try remoteQuery(Blocks.self,prefix+["block","ls","-s",s.id,"--json"],stage:"端末一覧").blocks ?? []
            // A block call addresses only an ID. Validate the entire namespace before querying any pane.
            for b in blocks {
                guard let id = b.block_id,!id.isEmpty,seen.insert(id).inserted else {
                    throw Failure("Rex の端末を一意に識別できません。")
                }
                if b.host_id == server && b.creator_name == "com.superlogical.terminal" {
                    candidates.append((s,id))
                }
            }
        }
        let terminals = try candidates.map { s,id in
            try Task.checkCancellation()
            let pwd = includePaths ? try? decoder.decode(WorkingDirectory.self,from:call(prefix+["block","call","-b",id,"pwd"])).pwd : nil
            return RemoteTerminal(session:s.id,block:id,title:s.label,path:pwd ?? "")
        }
        try Task.checkCancellation()
        guard !terminals.isEmpty else {throw Failure("サーバー照合済み · 接続先で Rex の端末を開いてください。")}
        return RemoteServer(host:host,server:server,terminals:terminals,sessions:sessions)
    }
    func connectRemote(_ folder:RemoteFolder)throws -> Snapshot {
        let records = try hosts()
        guard let host = records.first(where:{$0.id == folder.registration}) else {throw Failure("Rex の登録先がありません。")}
        let remote = try inspectRemote(host,registered:records,expected:folder.server,includePaths:folder.terminal == nil)
        let t = try remote.resolve(folder)
        return Snapshot(host:remote.server,sessions:remote.sessions,session:t.session,block:t.block,remoteCount:0)
    }
    func remotePrefix(_ folder:RemoteFolder)throws -> [String] {
        let records = try hosts()
        let matches = records.filter{$0.id == folder.registration}
        guard matches.count == 1,let host = matches.first,host.usable,
              records.filter({$0.label==host.label}).count == 1 else {throw Failure("Rex の接続先が変わりました。")}
        let prefix = ["-S",host.label]
        _ = try verifiedServer(prefix,expected:folder.server)
        return prefix
    }
    func workspaceDirectories(_ folder:RemoteFolder)throws -> [String] {
        guard RemoteFolder.valid(folder.path),folder.terminal != nil else {throw Failure("端末と絶対パスを選んでください。")}
        let root = URL(fileURLWithPath:folder.path,isDirectory:true)
        guard root.path.utf8.elementsEqual(folder.path.utf8) else {throw Failure("作業場所が一致しません。")}
        let snapshot = try connectRemote(folder)
        try Task.checkCancellation()
        let listing = try remoteList(root,folder:folder,block:snapshot.block)
        var seen = Set<String>()
        return try listing.filter{$0.file != true}.map {
            guard seen.insert($0.name).inserted else {throw Failure("同名のフォルダを区別できません。絶対パスを指定してください。")}
            return $0.name
        }
    }

    func remoteList(_ dir:URL,folder:RemoteFolder,block:String)throws -> [Entry] {
        struct Listing:Decodable {let status,path:String;let entries:[Entry]?;let truncated:Bool}
        if let pinned = folder.terminal,pinned.block != block {throw Failure("選択した端末が変わりました。")}
        try folder.check(dir.path)
        try WorkspacePath.check(dir.path,under:folder.path)
        let prefix = try remotePrefix(folder)
        let data = try JSONSerialization.data(withJSONObject:["path":dir.path,"files":true])
        let listing = try remoteQuery(Listing.self,prefix+["block","call","-b",block,"list_dir",String(decoding:data,as:UTF8.self)],stage:"フォルダ一覧")
        guard listing.status == "ok",!listing.truncated,listing.path.utf8.elementsEqual(dir.path.utf8) else {throw Failure("一覧が不完全かパスが一致しません。")}
        return (listing.entries ?? []).filter{ WorkspacePath.component($0.name) }
            .sorted{($0.file == true) == ($1.file == true) ? $0.name < $1.name : $0.file != true}
    }
}

extension Rex {
    func remoteRead(_ file:URL,folder:RemoteFolder,session:String,diff:Bool,reviewOperation:String? = nil)throws -> String {
        if let pinned = folder.terminal,pinned.session != session {throw Failure("選択したセッションが変わりました。")}
        try folder.check(file.path)
        let relative = String(file.path.dropFirst(folder.path.count+1))
        guard WorkspacePath.allows(relative) else {throw Failure("保護対象です。")}
        let prefix = try remotePrefix(folder)
        let token = "takt-"+UUID().uuidString
        let folderName = "/tmp/"+token
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(token)
        try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer {try? FileManager.default.removeItem(at:temp)}
        let script = #"""
        set -eu
        umask 077
        cd -P "$1"
        test "$PWD" = "$1"
        src=$2
        workspace=$1
        test ! -L "$src"
        parent=$(dirname "$src")
        while test ! -d "$parent"; do
          test "$parent" != "$workspace"
          parent=$(dirname "$parent")
        done
        test "$(cd -P "$parent" && pwd -P)" = "$parent"
        if test "$4" = add; then
          test ! -e "$src"
          test -d "$(dirname "$src")"
        elif test -e "$src"; then
          if test "$4" = update || test "$4" = delete; then
            test "$(find "$src" -prune -type f -links 1 -print)" = "$src"
          fi
          test -f "$src"
          test "$(wc -c < "$src")" -le 1048576
        else
          test "$4" = diff
        fi
        mkdir "$3"
        trap 'rm -f "$3/content"; rmdir "$3"' EXIT
        if test "$4" = add; then
          printf absent > "$3/content"
        elif test "$4" = diff; then
          git_program=git
          \#(Self.diffScript)
          takt_diff > "$3/content"
        else
          head -c 1048577 "$src" > "$3/content"
        fi
        test "$(wc -c < "$3/content")" -le 3000000
        trap - EXIT
        """#
        let run = prefix+["run","-s",session,"--shell=none","--focus=false","--wait","--json","--","/bin/sh","-c"]
        _ = try call(run+[script,"takt",folder.path,file.path,folderName,reviewOperation ?? (diff ? "diff":"read")])
        defer {
            if (try? remotePrefix(folder)) == prefix {
                _ = try? call(run+[#"/bin/rm -f "$1/content" && rmdir "$1""#,"takt",folderName])
            }
        }
        let result = temp.appendingPathComponent("content")
        guard try remotePrefix(folder) == prefix else {throw Failure("接続先が変わりました。")}
        _ = try call(prefix+["cp",":"+folderName+"/content",result.path])
        let data = try Data(contentsOf:result)
        guard data.count <= (diff ? 3000000:1048576),!data.contains(0),let text = String(data:data,encoding:.utf8) else {
            throw Failure("サイズまたは形式が対象外です。")
        }
        return diff && text.isEmpty ? "HEAD との差分はありません。":text
    }
}

struct SetupTarget:Sendable {
    let root:URL
    let remote:RemoteFolder?
    let host,session,block:String
    var label:String {remote.map{"Remote · "+$0.label} ?? "この Mac"}
    var action:Library.Action {remote.map{.remote($0)} ?? .add(root.path)}
}

extension Rex {
    func setupTarget(_ root:URL,remote:RemoteFolder?,expected:SetupTarget? = nil) throws -> SetupTarget {
        let snapshot:Snapshot
        if let remote {
            guard remote.path.utf8.elementsEqual(root.path.utf8) else {throw Failure("リモートの作業場所が一致しません。")}
            snapshot = try connectRemote(remote)
        } else {
            snapshot = try connectWorkspace()
        }
        guard !snapshot.host.isEmpty,!snapshot.session.isEmpty,!snapshot.block.isEmpty else {
            throw Failure("Rex の端末を確認できません。")
        }
        if let expected {
            guard expected.host == snapshot.host,expected.session == snapshot.session,
                  expected.block == snapshot.block,expected.root.path.utf8.elementsEqual(root.path.utf8),expected.remote == remote
            else {throw Failure("接続先が変わりました。ワークスペースを選び直してください。")}
        }
        try Task.checkCancellation()
        if let remote {
            _ = try remoteList(root,folder:remote,block:snapshot.block)
        } else {
            _ = try list(root,root:root,block:snapshot.block)
        }
        return SetupTarget(root:root,remote:remote,host:snapshot.host,session:snapshot.session,block:snapshot.block)
    }

    func checkSetupAgent(_ agent:Harness,target:SetupTarget,
                         stage:@MainActor @Sendable (String) async -> Void = {_ in}) async throws -> String {
        let verified = try setupTarget(target.root,remote:target.remote,expected:target)
        await stage("フォルダ確認済み · "+agent.rawValue+" の応答待ち")
        try Task.checkCancellation()
        let report:String
        switch agent {
        case .codex:
            _ = try await ask(.codex,root:verified.root,session:verified.session,prompt:nil,remote:verified.remote){_,_ in}
            report = "Codex · 読み取り専用の一時スレッドを確認しました。"
        case .pi:
            report = try await ask(.pi,root:verified.root,session:verified.session,prompt:nil,remote:verified.remote,selection:.diagnostic){_,_ in}
        }
        try Task.checkCancellation()
        await stage("応答受信済み · 端末を再確認中")
        let actual = try verified.remote.map{try connectRemote($0)} ?? connect()
        guard actual.host == verified.host,actual.session == verified.session,actual.block == verified.block else {
            throw Failure("診断中に端末が変更されました。")
        }
        return "Rex と双方向通信を確認\n"+report
    }
}

extension Rex {
    func diagnoseRemote(_ agent:Harness,folder:RemoteFolder,
                        stage:@MainActor @Sendable (String) async -> Void) async throws -> String {
        let root = URL(fileURLWithPath:folder.path,isDirectory:true)
        guard RemoteFolder.valid(folder.path),root.path.utf8.elementsEqual(folder.path.utf8) else {
            throw Failure("リモートの作業場所が不正です。")
        }
        try Task.checkCancellation()
        await stage("Rex の登録先と端末を照合中")
        let initial = try connectRemote(folder)
        let expected = SetupTarget(root:root,remote:folder,host:initial.host,session:initial.session,block:initial.block)
        await stage("Rex 接続済み · フォルダを確認中")
        return try await checkSetupAgent(agent,target:expected,stage:stage)
    }
}

struct TerminalRoute:Equatable,Sendable {
    struct Client:Identifiable,Equatable,Sendable {
        let id,label:String
    }
    let host,session,block,window,title:String
    let clients:[Client]
    let focused:Bool
}

extension Rex {
    func terminalRoute(_ expected:Snapshot,folder:RemoteFolder?)throws -> TerminalRoute {
        struct Status:Decodable {let host_id:String}
        struct Blocks:Decodable {
            struct Block:Decodable {let host_id,block_id,window_id,creator_name:String?}
            let blocks:[Block]
        }
        struct State:Decodable {
            struct Tab:Decodable {let window_id:String;let label,focused_block_id:String?}
            let session_id:String
            let label,active_window_id:String?
            let windows:[Tab]
        }
        struct Clients:Decodable {
            struct Info:Decodable {let kind,platform,name,label:String?}
            struct Row:Decodable {let client_id:String;let connection_state:String?;let info:Info?;let session_ids:[String]?}
            let clients:[Row]
        }
        let prefix = try folder.map{try remotePrefix($0)} ?? []
        func read<T:Decodable>(_ type:T.Type,_ args:[String]) throws -> T {
            try JSONDecoder().decode(type,from:call(prefix+args))
        }
        let stale = Failure("Rex の接続端末が変わりました。再接続してください。")
        guard expected.sameTerminal(as:expected),
              try read(Status.self,["api","call","server.status"]).host_id == expected.host else {throw stale}
        let blocks = try read(Blocks.self,["block","ls","-s",expected.session,"--json"]).blocks.filter{$0.block_id == expected.block}
        guard blocks.count == 1,blocks[0].host_id == expected.host,blocks[0].creator_name == "com.superlogical.terminal",
              let window = blocks[0].window_id,!window.isEmpty else {throw stale}
        let state = try read(State.self,["session","inspect",expected.session,"--json"])
        guard state.session_id == expected.session,let tab = state.windows.first(where:{$0.window_id == window}) else {throw stale}
        let rows = try read(Clients.self,["client","ls","--json"]).clients
        let clients = rows.compactMap { row -> TerminalRoute.Client? in
            guard let info = row.info,info.kind == "app",info.platform == "macos",info.name == "Rex",
                  row.connection_state == "connected",row.session_ids?.contains(expected.session) == true,
                  !row.client_id.isEmpty else {return nil}
            return .init(id:row.client_id,label:info.label ?? "Rex")
        }
        guard !clients.isEmpty,Set(clients.map(\.id)).count == clients.count else {
            throw Failure("このセッションに接続中の Rex アプリが見つかりません。")
        }
        return TerminalRoute(host:expected.host,session:expected.session,block:expected.block,window:window,
                             title:[state.label,tab.label].compactMap{$0}.joined(separator:" / "),clients:clients,
                             focused:state.active_window_id == window && tab.focused_block_id == expected.block)
    }

    func showTerminal(_ expected:Snapshot,folder:RemoteFolder?,route:TerminalRoute,client:TerminalRoute.Client,focusPane:Bool = false)throws {
        struct Actions:Decodable {
            struct Action:Decodable {
                struct Arguments:Decodable {
                    struct Property:Decodable {}
                    let properties:[String:Property]?
                }
                let name:String
                let args:Arguments?
            }
            let actions:[Action]
        }
        let current = try terminalRoute(expected,folder:folder)
        guard route.host == current.host,route.session == current.session,route.block == current.block,
              route.window == current.window,route.clients.contains(client),current.clients.contains(client) else {
            throw Failure("Rex の表示先が変わりました。選び直してください。")
        }
        let prefix = try folder.map{try remotePrefix($0)} ?? []
        let app = prefix+["-C",client.id]
        let actions = try JSONDecoder().decode(Actions.self,from:call(app+["actions","--json"]))
        guard actions.actions.contains(where:{action in
            action.name == "session.select" && action.args?.properties?["session_id"] != nil && action.args?.properties?["window_id"] != nil
        }) else {throw Failure("Rex がセッション選択に対応していません。")}
        try Task.checkCancellation()
        _ = try call(app+["do","session.select","session_id="+route.session,"window_id="+route.window])
        try Task.checkCancellation()
        let selected = try terminalRoute(expected,folder:folder)
        guard selected.window == route.window,selected.clients.contains(client) else {
            throw Failure("タブ選択中に接続端末が変わりました。選び直してください。")
        }
        guard focusPane,!selected.focused else {return}
        try Task.checkCancellation()
        _ = try call(prefix+["block","focus","-s",route.session,"-w",route.window,route.block])
        let after = try terminalRoute(expected,folder:folder)
        guard after.window == route.window,after.focused,after.clients.contains(client) else {
            throw Failure("Rex のタブと端末の選択を確認できませんでした。")
        }
    }
}
