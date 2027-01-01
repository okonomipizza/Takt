import Foundation
import SQLite3

enum WorkspacePath {
    static func component(_ part:String) -> Bool {
        let name = part.lowercased()
        return !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") &&
            name.rangeOfCharacter(from:.controlCharacters) == nil &&
            !["id_rsa","id_ed25519","id_dsa","id_ecdsa","credentials","credentials.json","secrets.json"].contains(name) &&
            !["pem","key","p12","pfx","mobileprovision"].contains((name as NSString).pathExtension)
    }
    static func allows(_ relative:String) -> Bool {
        relative.components(separatedBy:"/").allSatisfy(component)
    }
    static func check(_ path:String, under root:String) throws {
        if path == root {return}
        let prefix = root == "/" ? "/" : root + "/"
        guard path.utf8.starts(with:prefix.utf8),
              allows(String(decoding:path.utf8.dropFirst(prefix.utf8.count),as:UTF8.self)) else {
            throw Failure("保護対象または Workspace 外のパスです。")
        }
    }
}

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}
struct Session: Decodable, Identifiable, Sendable {
    let session_id: String
    let label: String
    var id: String { session_id }
}
struct Entry: Decodable, Identifiable, Sendable {
    let name: String
    let file: Bool?
    var id: String { name }
}
struct Snapshot: Sendable {
    let host: String
    let sessions: [Session]
    let session: String
    let block: String
    let remoteCount: Int
    func sameTerminal(as other:Snapshot)->Bool {
        !host.isEmpty && !session.isEmpty && !block.isEmpty &&
        host == other.host && session == other.session && block == other.block
    }
}

struct LocalTerminalChoices {
    var options:[Snapshot] = []
    var block:String?
    var selected:Snapshot? {options.first{$0.block == block}}
    mutating func refresh(_ items:[Snapshot],preferred:Snapshot?) {
        let prior = selected ?? preferred
        options = items
        if let prior {block = items.first{$0.sameTerminal(as:prior)}?.block}
        else {block = items.count == 1 ? items.first?.block:nil}
    }
}

enum TaktLocal {
    static let identity = "takt-local-v1"
    static func invoke(_ args:[String],input:Data? = nil)throws -> Data {
        let task = Process(),output = Pipe(),source = Pipe()
        guard let binary = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("takt-server"),
              FileManager.default.isExecutableFile(atPath:binary.path) else {throw Failure("Takt Server が見つかりません。")}
        task.executableURL = binary
        task.arguments = args
        task.standardOutput = output
        task.standardInput = source
        task.standardError = FileHandle.nullDevice
        try task.run()
        if let input {try source.fileHandleForWriting.write(contentsOf:input)}
        try source.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else {throw Failure("Takt Server で処理を完了できませんでした。")}
        return data
    }
    static var runtime:String {
        #if AGENT_RECONNECT_TEST
        return Bundle.main.executableURL!.deletingLastPathComponent().path
        #elseif APP_RESTART_TEST
        return "/private/tmp/takt-test-v4-\(getuid())"
        #else
        return "/private/tmp/takt-local-v4-\(getuid())"
        #endif
    }
    static func snapshot()throws -> Snapshot {
        struct Hello:Decodable {let Boot:String;let `Protocol`:Int}
        let hello = try JSONDecoder().decode(Hello.self,from:invoke(["local",runtime]))
        guard hello.Protocol == 1,!hello.Boot.isEmpty else {throw Failure("Takt Server のバージョンを確認してください。")}
        return Snapshot(host:identity,sessions:[Session(session_id:identity,label:"この Mac")],session:identity,block:identity,remoteCount:0)
    }
    struct Reply<T:Decodable>:Decodable {let id:String;let result:T?;let error:String?}
    static func file<T:Decodable>(_ type:T.Type,_ method:String,_ path:URL,root:URL)throws -> T {
        let base = root.resolvingSymlinksInPath().standardizedFileURL.path
        let absolute = path.standardizedFileURL.path
        try WorkspacePath.check(absolute,under:base)
        let relative = absolute == base ? "" : String(absolute.dropFirst(base.count+1))
        let query = try JSONEncoder().encode(["method":method,"path":relative,"id":"2"])
        let input = Data("{\"id\":\"1\",\"method\":\"hello\"}\n".utf8)+query+Data([10])
        let rows = try invoke(["stdio",base],input:input).split(separator:10)
        guard rows.count==2 else {throw Failure("Takt Server の応答が不完全です。")}
        let reply = try JSONDecoder().decode(Reply<T>.self,from:rows[1])
        guard reply.id=="2",let value = reply.result else {throw Failure("ファイルを開けません。形式・サイズ・アクセス権を確認してください。")}
        return value
    }
}

actor Rex {
    var nativeLocal:Bool {
        #if PROBE || RENDER_TEST
        return transport == nil
        #else
        return true
        #endif
    }
    #if PROBE || RENDER_TEST
    let transport:(@Sendable ([String]) throws -> Data)?
    init(transport:(@Sendable ([String]) throws -> Data)? = nil) {self.transport=transport}
    #endif
    #if PROBE
    private(set) var fixtureHarness:URL?
    init(fixtureHarness:URL,transport:(@Sendable ([String]) throws -> Data)? = nil) {
        self.transport = transport
        self.fixtureHarness = fixtureHarness
    }
    #endif
    private struct Server: Decodable { let host_id: String }
    private struct Hosts: Decodable {
        struct Record: Decodable {}
        let hosts: [Record]?
    }
    private struct Sessions: Decodable { let sessions: [Session]? }
    private struct Blocks: Decodable {
        struct Block: Decodable { let block_id, creator_name, host_id: String? }
        let blocks: [Block]?
    }
    private struct Listing: Decodable {
        let status: String
        let entries: [Entry]?
        let truncated: Bool
    }

    func call(_ args: [String]) throws -> Data {
        #if PROBE || RENDER_TEST
        if let transport {return try transport(args)}
        #endif
        guard args.first=="run",args.dropFirst().first=="-s",args.dropFirst(2).first==TaktLocal.identity,
              let separator = args.firstIndex(of:"--"),separator+1<args.count else {
            throw Failure("この接続は Takt Server への移行が必要です。")
        }
        let mode = args[..<separator].contains("--wait") ? "wait":"launch"
        return try TaktLocal.invoke(["local",TaktLocal.runtime,mode]+Array(args.dropFirst(separator+1)))
    }
    private func get<T: Decodable>(_ type: T.Type, _ args: [String]) throws -> T {
        try JSONDecoder().decode(type, from: call(args))
    }
    // The workspace owns this Rex instance. Only an explicit refresh may pick another terminal.
    private var localTerminal: Snapshot?
    func localOptions() throws -> [Snapshot] {
        if nativeLocal {return [try TaktLocal.snapshot()]}
        let host = try get(Server.self, ["api","call","server.status"]).host_id
        let sessions = try get(Sessions.self, ["ls","--json"]).sessions ?? []
        guard !host.isEmpty else {throw Failure("この Mac を識別できません。")}
        var result:[Snapshot] = []
        var seen = Set<String>()
        var blocks = Set<String>()
        for session in sessions {
            try Task.checkCancellation()
            guard !session.id.isEmpty,seen.insert(session.id).inserted else {throw Failure("Rex セッションを識別できません。")}
            let items = try get(Blocks.self, ["block","ls","-s",session.id,"--json"]).blocks ?? []
            for item in items {
                guard let id = item.block_id,!id.isEmpty,blocks.insert(id).inserted else {throw Failure("Rex 端末を識別できません。")}
                guard item.host_id == host,item.creator_name == "com.superlogical.terminal" else {continue}
                result.append(Snapshot(host:host,sessions:[session],session:session.id,block:id,remoteCount:0))
            }
        }
        return result
    }
    func selectLocalTerminal(_ expected:Snapshot) throws {
        let verified = try connect(resuming:expected)
        try Task.checkCancellation()
        localTerminal = verified
    }
    func connectWorkspace() throws -> Snapshot {
        let selected = try connect(resuming:localTerminal)
        localTerminal = selected
        return selected
    }
    func connectWorkspace(store:Notebook,session:LocalSession,opening:SetupTarget? = nil) throws -> Snapshot {
        let saved = try store.localTerminal(session)
        let expected:Snapshot?
        if let opening {
            guard opening.remote == nil,opening.root.path.utf8.elementsEqual(session.path.utf8) else {
                throw Failure("確認した作業場所が変わりました。")
            }
            expected = Snapshot(host:opening.host,sessions:[],session:opening.session,block:opening.block,remoteCount:0)
        } else {
            expected = nativeLocal && saved?.host != TaktLocal.identity ? localTerminal : (saved ?? localTerminal)
        }
        let selected = try connect(resuming:expected)
        try Task.checkCancellation()
        if saved?.sameTerminal(as:selected) != true {
            try store.rememberLocalTerminal(selected,for:session)
        }
        localTerminal = selected
        return selected
    }
    func connect() throws -> Snapshot { try connect(resuming:localTerminal) }
    private func connect(resuming expected: Snapshot?) throws -> Snapshot {
        if nativeLocal {
            let current = try TaktLocal.snapshot()
            guard expected == nil || current.sameTerminal(as:expected!) else {throw Failure("Takt Server の接続先が変わりました。")}
            return current
        }
        let local = try get(Server.self, ["api","call","server.status"])
        let sessions = try get(Sessions.self, ["ls","--json"]).sessions ?? []
        var block = "", session = ""
        if let expected {
            guard local.host_id == expected.host,
                  sessions.filter({$0.id == expected.session}).count == 1 else {
                throw Failure("選択済みの Rex セッションを特定できません。端末を確認して再接続してください。")
            }
        }
        for s in sessions where expected == nil || s.id == expected?.session {
            let items = try get(Blocks.self, ["block","ls","-s",s.id,"--json"])
            if let expected {
                guard items.blocks?.filter({$0.block_id == expected.block}).count == 1 else {
                    throw Failure("選択済みの Rex 端末を特定できません。端末を確認して再接続してください。")
                }
            }
            if let id = items.blocks?.first(where: {
                (expected == nil || $0.block_id == expected?.block) &&
                $0.host_id == local.host_id && $0.creator_name == "com.superlogical.terminal"
            })?.block_id {
                block = id
                session = s.id
                break
            }
        }
        guard !block.isEmpty else { throw Failure("Rex でローカルのターミナルを1つ開いてください。") }
        let count = try get(Hosts.self, ["hosts","--json"]).hosts?.count ?? 0
        return Snapshot(host:local.host_id,sessions:sessions,session:session,block:block,remoteCount:count)
    }

    static func checked(_ path: URL, in root: URL) throws -> URL {
        let base = root.standardizedFileURL.resolvingSymlinksInPath().path
        var ancestor = path.standardizedFileURL
        var missing:[String] = []
        while ancestor.path != "/" && !FileManager.default.fileExists(atPath:ancestor.path) {
            guard (try? FileManager.default.destinationOfSymbolicLink(atPath:ancestor.path)) == nil else {
                throw Failure("リンク先がありません。")
            }
            missing.append(ancestor.lastPathComponent)
            ancestor.deleteLastPathComponent()
        }
        var target = ancestor.resolvingSymlinksInPath()
        for component in missing.reversed() {target.appendPathComponent(component)}
        try WorkspacePath.check(target.path,under:base)
        return target
    }
    func list(_ dir: URL, root: URL, block: String) throws -> [Entry] {
        let path = try Self.checked(dir,in:root).path
        if nativeLocal {
            guard block==TaktLocal.identity else {throw Failure("ローカル端末を確認してください。")}
            return try TaktLocal.file([Entry].self,"list",URL(fileURLWithPath:path),root:root).sorted {
                if ($0.file == true) != ($1.file == true) {return $0.file != true}
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        }
        let data = try JSONSerialization.data(withJSONObject:["path":path,"files":true])
        let reply = try get(Listing.self,["block","call","-b",block,"list_dir",String(decoding:data,as:UTF8.self)])
        guard reply.status == "ok" else { throw Failure("フォルダを開けません。") }
        guard !reply.truncated else { throw Failure("件数が多いため、下位フォルダを直接選んでください。") }
        return (reply.entries ?? []).filter { WorkspacePath.component($0.name) }.sorted {
            if ($0.file == true) != ($1.file == true) { return $0.file != true }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
    func text(_ file: URL, root: URL) throws -> String {
        let url = try Self.checked(file,in:root)
        if nativeLocal {return try TaktLocal.file(String.self,"read",url,root:root)}
        let info = try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
        guard info.isRegularFile == true, (info.fileSize ?? Int.max) <= 1_048_576,
              url.path.rangeOfCharacter(from:CharacterSet(charactersIn:"*?[]")) == nil
        else { throw Failure("通常のテキストファイル（1 MiB 以下）を選んでください。") }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? FileManager.default.removeItem(at:temp) }
        let dest = temp.appendingPathComponent("source")
        _ = try call(["cp",":"+url.path,dest.path])
        let body = try String(contentsOf:dest,encoding:.utf8)
        guard !body.utf8.contains(0) else { throw Failure("バイナリは表示できません。") }
        return body
    }
}

struct Memo: Identifiable {
    let id: Int64
    let body: String
}
struct Notebook {
    let url: URL
    func read(_ key: String, adding: String? = nil) throws -> [Memo] {
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open(url.path,&db) == SQLITE_OK else { throw Failure("SQLite を開けません。") }
        func check(_ code: Int32, _ ok: Int32 = SQLITE_OK) throws {
            if code != ok { throw Failure(String(cString:sqlite3_errmsg(db))) }
        }
        try check(sqlite3_exec(db,"PRAGMA journal_mode=WAL; CREATE TABLE IF NOT EXISTS pilot_notes(id INTEGER PRIMARY KEY, workspace TEXT NOT NULL, body TEXT NOT NULL);",nil,nil,nil))
        func run(_ sql:String, _ values:[String]) throws -> [Memo] {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            try check(sqlite3_prepare_v2(db,sql,-1,&stmt,nil))
            for (i,value) in values.enumerated() {
                try check(sqlite3_bind_text(stmt,Int32(i+1),value,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self)))
            }
            var notes:[Memo] = []
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_DONE { return notes }
                try check(rc, SQLITE_ROW)
                notes.append(Memo(id:sqlite3_column_int64(stmt,0),body:String(cString:sqlite3_column_text(stmt,1))))
            }
        }
        if let adding { _ = try run("INSERT INTO pilot_notes(workspace,body) VALUES (?,?)",[key,adding]) }
        return try run("SELECT id,body FROM pilot_notes WHERE workspace=? ORDER BY id DESC LIMIT 100",[key])
    }
}

extension Rex {
    func diff(_ file: URL, root: URL, session: String) throws -> String {
        let path = try Self.checked(file, in: root)
        var dir = path.deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath:dir.appendingPathComponent(".git").path) {
            guard dir.path != "/" else { return "Git リポジトリではありません。" }
            dir.deleteLastPathComponent()
        }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:tmp,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? FileManager.default.removeItem(at:tmp) }
        let output = tmp.appendingPathComponent("changes")
        let script = """
        set -eu
        umask 077
        src=$1
        workspace=$3
        git_program=/usr/bin/git
        \(Self.diffScript)
        takt_diff > "$2.part"
        mv "$2.part" "$2"
        """
        _ = try call(["run","-s",session,"--shell=none","--focus=false","--wait","--json","--",
                      "/bin/sh","-c",script,"takt",path.path,output.path,root.resolvingSymlinksInPath().path])
        let size = try output.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        guard size <= 3_000_000 else { throw Failure("差分が大きすぎます。") }
        if size == 0 { return "HEAD との差分はありません。" }
        return try String(contentsOf:output,encoding:.utf8)
    }
}

enum Harness: String, CaseIterable, Sendable {
    case codex = "Codex", pi = "Pi"

    var executable: String? {
        let name = rawValue.lowercased()
        let paths = ["/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS",
                     "/opt/homebrew/bin","/usr/local/bin","/etc/profiles/per-user/" + NSUserName() + "/bin",
                     NSHomeDirectory()+"/.local/bin",NSHomeDirectory()+"/.nix-profile/bin"]
        return paths.map { $0 + "/" + name }.first(where:FileManager.default.isExecutableFile)
    }

    var handshake: String {
        switch self {
        case .codex: return #"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"takt","version":"0.103.10"}}}"#
        case .pi: return #"{"id":"takt","type":"get_state"}"#
        }
    }

    func check(_ data:Data) throws -> String {
        for line in data.split(separator:10) {
            guard let json = try? JSONSerialization.jsonObject(with:Data(line)) as? [String:Any] else {continue}
            switch self {
            case .codex:
                if json["id"] as? Int == 1, let result = json["result"] as? [String:Any],
                   result["userAgent"] is String {return "初期化に成功"}
            case .pi:
                if json["id"] as? String == "takt", json["command"] as? String == "get_state",
                   json["success"] as? Bool == true, let state = json["data"] as? [String:Any] {
                    return state["model"] is [String:Any] ? "状態取得に成功・モデルあり" : "状態取得に成功・モデル未選択"
                }
            }
        }
        throw Failure(rawValue + " の初期応答を確認できませんでした。")
    }
}

extension Rex {
    func probeHarness(_ harness:Harness) throws -> String {
        guard let binary = harness.executable else {throw Failure(harness.rawValue + " が見つかりません。")}
        let session = try connect().session
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer {try? fm.removeItem(at:dir)}
        try (harness.handshake+"\n").write(to:dir.appendingPathComponent("request"),atomically:true,encoding:.utf8)
        // Keep stdin open through the response. Never put messages in the Rex command line.
        let script = #"""
        umask 077
        cd "$1" || exit 1
        shift
        export PATH="$(dirname "$1"):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"
        mkfifo input || exit 1
        exec 3<>input
        "$@" <input >reply 2>diagnostic 3>&- &
        agent=$!
        trap 'kill "$agent" 2>/dev/null || true' EXIT
        cat request >&3
        for ((i=0;i<80;i++)); do
          if test -s reply || ! kill -0 "$agent" 2>/dev/null; then break; fi
          sleep 0.05
        done
        exit 0
        """#
        let args = harness == .codex ? ["app-server","--listen","stdio://"] :
            ["--mode","rpc","--no-session","--no-extensions","--no-skills","--no-tools"]
        _ = try call(["run","-s",session,"--shell=none","--focus=false","--wait","--json","--",
                      "/bin/bash","-c",script,"takt",dir.path,binary]+args)
        return try harness.check(Data(contentsOf:dir.appendingPathComponent("reply")))
    }
}

enum WakeState:Equatable {
    case ready, sleeping, checking(UUID)
    var paused:Bool {self != .ready}
    mutating func finish(_ id:UUID) -> Bool {
        guard self == .checking(id) else {return false}
        self = .ready
        return true
    }
}

extension Rex {
    func verifyAfterWake(_ expected:Snapshot,folder:RemoteFolder?)throws -> Snapshot {
        try Task.checkCancellation()
        let observed = try folder.map {try connectRemote($0)} ?? connect(resuming:expected)
        try Task.checkCancellation()
        guard observed.sameTerminal(as:expected) else {
            throw Failure("スリープ前と Takt Server の接続先または端末が異なります。")
        }
        return observed
    }
}
