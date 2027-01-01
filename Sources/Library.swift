import Foundation

struct LocalSession:Identifiable,Equatable {
    let id, space, path, title, scope:String
    let deleted: Bool
}
struct LocalSpace:Identifiable {
    let id,path:String
    let deleted:Bool
    var remote:RemoteFolder? = nil
    var name:String {URL(fileURLWithPath:remote?.path ?? path).lastPathComponent}
    var display:String {remote.map{$0.label+" · "+$0.path} ?? path}
}
struct Library {
    var spaces:[LocalSpace] = []
    var sessions:[LocalSession] = []
    var current:LocalSession?
    var remote:RemoteFolder? {spaces.first{$0.id == current?.space}?.remote}
    enum TrashTarget {
        case session(LocalSession)
        case workspace(String,[LocalSession])
        var id:String {
            switch self {
            case .session(let session):session.id
            case .workspace(let id,_):id
            }
        }
        var count:Int {
            switch self {
            case .session:1
            case .workspace(_,let sessions):sessions.count
            }
        }
    }
    enum Action {
        case importCopy(LocalSession,SessionFile)
        case remote(RemoteFolder)
        case load(String), add(String), create(String,String,Harness? = nil), select(String)
        case trash(TrashTarget), restore(String,asName:String? = nil)
    }
    static func titleKey(_ title:String) -> String {
        title.trimmingCharacters(in:.whitespacesAndNewlines)
            .folding(options:[.widthInsensitive,.caseInsensitive],locale:Locale(identifier:"ja_JP"))
    }
    func nextSessionTitle(in space:String) -> String {
        let used = Set(children(space).map{OperationRequest.clean($0.title)})
        var number = 1
        while used.contains(OperationRequest.clean("セッション "+String(number))) {number += 1}
        return "セッション "+String(number)
    }
    func restoreSuggestion(_ item:LocalSession) -> String? {
        let used = Set(children(item.space).map{Self.titleKey($0.title)})
        guard used.contains(Self.titleKey(item.title)) else {return nil}
        var index = 1
        while true {
            let suffix = index == 1 ? "（復元）" : "（復元 "+String(index)+"）"
            let candidate = String(item.title.prefix(100-suffix.count))+suffix
            if !used.contains(Self.titleKey(candidate)) {return candidate}
            index += 1
        }
    }
    // Keep the same visual identifier when voice filters or reorders the list.
    func sessionLabels(_ space:String) -> [String:String] {
        let groups = Dictionary(grouping:children(space)){OperationRequest.clean($0.title)}
        var labels = [String:String]()
        for group in groups.values where group.count > 1 {
            var length = 4
            while Set(group.map{$0.id.prefix(length)}).count < group.count {
                length += 1
            }
            for item in group { labels[item.id] = item.title+" · "+String(item.id.prefix(length)) }
        }
        return labels
    }
    func sessionLabel(_ item:LocalSession) -> String {
        sessionLabels(item.space)[item.id] ?? item.title
    }
    func children(_ id:String)->[LocalSession] {sessions.filter{$0.space == id && !$0.deleted}}
}
extension Notebook {
    func library(_ action:Library.Action,collectExpired:Bool = false) throws -> Library {
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        let db = try Connection(url)
        try db.run("PRAGMA foreign_keys=ON")
        try db.run("PRAGMA journal_mode=WAL")
        try db.run("BEGIN IMMEDIATE")
        do {
            let initial = try db.run("SELECT 1 FROM sqlite_master WHERE type='table' AND name='local_spaces'").isEmpty
            try db.run("CREATE TABLE IF NOT EXISTS local_spaces(id TEXT PRIMARY KEY,path TEXT UNIQUE NOT NULL,deleted TEXT)")
            try db.run("CREATE TABLE IF NOT EXISTS local_terminals(space TEXT PRIMARY KEY REFERENCES local_spaces ON DELETE CASCADE,host TEXT NOT NULL,session TEXT NOT NULL,block TEXT NOT NULL)")
            try db.run("CREATE TABLE IF NOT EXISTS local_sessions(id TEXT PRIMARY KEY,space TEXT REFERENCES local_spaces NOT NULL,title TEXT NOT NULL,scope TEXT NOT NULL UNIQUE,deleted TEXT)")
            try db.run("CREATE TABLE IF NOT EXISTS session_readers(session TEXT PRIMARY KEY REFERENCES local_sessions ON DELETE CASCADE,state TEXT NOT NULL)")
            try db.run("CREATE TABLE IF NOT EXISTS branch_readers(session TEXT NOT NULL REFERENCES local_sessions ON DELETE CASCADE,branch TEXT NOT NULL,state TEXT NOT NULL,PRIMARY KEY(session,branch))")
            try db.run("CREATE TABLE IF NOT EXISTS local_selection(slot INTEGER PRIMARY KEY CHECK(slot=1),session TEXT REFERENCES local_sessions)")
            try db.run("CREATE TABLE IF NOT EXISTS remote_spaces(key TEXT PRIMARY KEY, data TEXT NOT NULL)")
            var active = try db.run("SELECT session FROM local_selection").first?.first ?? ""
            func register(_ path:String) throws -> String {
                guard !path.isEmpty else {return ""}
                if let row = try db.run("SELECT id,deleted FROM local_spaces WHERE path=?",[path]).first {
                    guard row[1].isEmpty else {throw Failure("このフォルダはゴミ箱から復元できます。")}
                    if let id = try db.run("SELECT id FROM local_sessions WHERE space=? AND deleted IS NULL ORDER BY (id=?) DESC, rowid LIMIT 1",[row[0],active]).first?.first {
                        return id
                    }
                    // A trashed session may still own the original workspace scope.
                    let id = UUID().uuidString
                    try db.run("INSERT INTO local_sessions(id,space,title,scope) VALUES(?,?,'新しい会話',?)",[id,row[0],"session:"+id])
                    return id
                }
                let space = UUID().uuidString, session = UUID().uuidString
                try db.run("INSERT INTO local_spaces(id,path) VALUES(?,?)",[space,path])
                try db.run("INSERT INTO local_sessions(id,space,title,scope) VALUES(?,?,'開発メモ',?)",[session,space,"local:"+path])
                return session
            }
            switch action {
            case .remote(let folder):
                guard RemoteFolder.valid(folder.path),!folder.server.isEmpty,!folder.registration.isEmpty else {throw Failure("リモートパスが不正です。")}
                let encoded = String(decoding:try JSONEncoder().encode(folder),as:UTF8.self)
                try db.run("INSERT OR REPLACE INTO remote_spaces VALUES(?,?)",[folder.key,encoded])
                active = try register(folder.key)
            case .load(let old):
                if collectExpired {try db.collectTrash()}
                if initial {
                    active = try register(old.hasPrefix("/") ? old:"")
                    for table in ["takt_active","pilot_notes"] {
                        if try db.run("SELECT 1 FROM sqlite_master WHERE type='table' AND name=?",[table]).isEmpty {continue}
                        let sql = table == "pilot_notes" ? "SELECT DISTINCT workspace FROM pilot_notes WHERE workspace LIKE '/%'" : "SELECT substr(scope,7) FROM takt_active WHERE scope LIKE 'local:/%'"
                        for row in try db.run(sql) {_ = try register(row[0])}
                    }
                }
            case .add(let path): active = try register(path)
            case .importCopy(let target,let file):
                guard active == target.id,try !db.run("""
                  SELECT 1 FROM local_sessions s JOIN local_spaces w ON w.id=s.space
                  WHERE s.id=? AND w.id=? AND s.deleted IS NULL AND w.deleted IS NULL
                  """,[active,target.space]).isEmpty else {throw Failure("保存先を再選択してください。")}
                active = UUID().uuidString
                let scope = "session:"+active
                try db.run("INSERT INTO local_sessions(id,space,title,scope) VALUES(?,?,?,?)",[active,target.space,"取込 · "+String(file.title.prefix(94)),scope])
                try file.insert(into:db,scope:scope)
            case .create(let space,let title,let recipient):
                let name = title.trimmingCharacters(in:.whitespacesAndNewlines)
                guard !name.isEmpty, name.count <= 100, try !db.run("SELECT 1 FROM local_spaces WHERE id=? AND deleted IS NULL",[space]).isEmpty else {throw Failure("セッション名と保存先を確認してください。")}
                active = UUID().uuidString
                try db.run("INSERT INTO local_sessions(id,space,title,scope) VALUES(?,?,?,?)",[active,space,name,"session:"+active])
                if let recipient {
                    try db.prepareConversation()
                    let branch = UUID().uuidString
                    let scope = "session:"+active
                    try db.run("INSERT INTO takt_branches(id,scope,title) VALUES(?,?,'メイン')",[branch,scope])
                    try db.run("INSERT INTO takt_active VALUES(?,?)",[scope,branch])
                    try db.run("INSERT INTO branch_recipients(branch,agent) VALUES(?,?)",[branch,recipient.rawValue])
                }
            case .select(let id): active = id
            case .trash(let target):
                // Compare the reviewed snapshot inside the same write transaction.
                let stale = Failure("確認中に削除対象が変わりました。一覧を更新して、もう一度確認してください。")
                let query = """
                    SELECT s.id,w.id,w.path,s.title,s.scope FROM local_sessions s
                    JOIN local_spaces w ON s.space=w.id
                    WHERE s.deleted IS NULL AND w.deleted IS NULL AND
                    """
                switch target {
                case .session(let item):
                    let rows = try db.run(query+" s.id=?",[item.id])
                    guard !item.deleted,rows == [[item.id,item.space,item.path,item.title,item.scope]] else {throw stale}
                    try db.run("UPDATE local_sessions SET deleted=CURRENT_TIMESTAMP WHERE id=?",[item.id])
                case .workspace(let id,let expected):
                    let rows = try db.run(query+" w.id=? ORDER BY s.rowid",[id])
                    guard try !db.run("SELECT 1 FROM local_spaces WHERE id=? AND deleted IS NULL",[id]).isEmpty,
                          rows == expected.map({[$0.id,$0.space,$0.path,$0.title,$0.scope]}) else {throw stale}
                    try db.run("UPDATE local_spaces SET deleted=CURRENT_TIMESTAMP WHERE id=?",[id])
                }
            case .restore(let id,let replacement):
                if let row = try db.run("""
                    SELECT s.space,s.title FROM local_sessions s JOIN local_spaces w ON w.id=s.space
                    WHERE s.id=? AND s.deleted IS NOT NULL AND w.deleted IS NULL
                    """,[id]).first {
                    let name = replacement?.trimmingCharacters(in:.whitespacesAndNewlines) ?? row[1]
                    let existing = try db.run("SELECT title FROM local_sessions WHERE space=? AND deleted IS NULL",[row[0]])
                    guard !name.isEmpty,name.count <= 100,
                          !existing.contains(where:{Library.titleKey($0[0]) == Library.titleKey(name)}) else {
                        throw Failure("復元先で使われていない名前を100文字以内で指定してください。")
                    }
                    try db.run("UPDATE local_sessions SET deleted=NULL,title=? WHERE id=?",[name,id])
                } else {
                    guard replacement == nil,
                          try !db.run("SELECT 1 FROM local_spaces WHERE id=? AND deleted IS NOT NULL",[id]).isEmpty
                    else {throw Failure("復元対象を確認してください。親のワークスペースを先に復元してください。")}
                    try db.run("UPDATE local_spaces SET deleted=NULL WHERE id=?",[id])
                }
            }
            var spaces = try db.run("SELECT id,path,deleted FROM local_spaces ORDER BY rowid").map{LocalSpace(id:$0[0],path:$0[1],deleted:!$0[2].isEmpty)}
            for i in spaces.indices where spaces[i].path.hasPrefix("rex:") {
                guard let raw = try db.run("SELECT data FROM remote_spaces WHERE key=?",[spaces[i].path]).first?.first,
                      let folder = try? JSONDecoder().decode(RemoteFolder.self,from:Data(raw.utf8)),
                      folder.key == spaces[i].path, RemoteFolder.valid(folder.path) else {throw Failure("リモート登録を復元できません。")}
                spaces[i].remote = folder
            }
            let sessions = try db.run("SELECT s.id,w.id,w.path,s.title,s.scope,s.deleted FROM local_sessions s JOIN local_spaces w ON w.id=s.space ORDER BY s.rowid").map{LocalSession(id:$0[0],space:$0[1],path:$0[2],title:$0[3],scope:$0[4],deleted:!$0[5].isEmpty)}
            let visible = Set(spaces.filter{!$0.deleted}.map(\.id))
            let options = sessions.filter{visible.contains($0.space) && !$0.deleted}
            let priorSpace = sessions.first{$0.id == active}?.space
            let current = options.first{$0.id == active} ?? options.first{$0.space == priorSpace} ?? options.first
            if case .select = action, current?.id != active {throw Failure("セッションが見つかりません。")}
            try db.run("INSERT OR REPLACE INTO local_selection VALUES(1,NULLIF(?,''))",[current?.id ?? ""])
            try db.run("COMMIT")
            return Library(spaces:spaces,sessions:sessions,current:current)
        } catch {
            _ = try? db.run("ROLLBACK")
            throw error
        }
    }
}

struct ReaderState:Codable,Equatable,Sendable {
    let host,path:String
    let diff,visible,changesOnly:Bool
    let expanded:[String]
    let selection:NSRange?
    let digest:Data?
    let x,y:Double
    struct Visual:Codable,Equatable,Sendable {
        let message,artifact:String
        func resolve(_ messages:[Message])->Artifact? {
            guard let note = messages.first(where:{$0.id == message}),Harness(rawValue:note.role) != nil else {return nil}
            return VisualReply(note.body).items.first{$0.id == artifact}
        }
    }
    var visual:Visual? = nil
    var otherVisuals:[Visual]? = nil

    struct Pages {
        var active = 0
        var entries:[Int:(String,Artifact)] = [:]
    }
    func pages(in messages:[Message]) -> Pages {
        var result = Pages()
        for ref in (otherVisuals ?? []).prefix(2) {
            if let item = ref.resolve(messages) {result.entries[item.page] = (ref.message,item)}
        }
        if let visual,let item = visual.resolve(messages) {
            result.entries[item.page] = (visual.message,item)
            result.active = item.page
        }
        return result
    }
    var worktree:String? = nil
    var split:Bool? = nil
    var splitSelection:PatchSelection? = nil

    func restoredSelection(_ patch:String,rows:[PatchRow])->PatchSelection? {
        guard let value = splitSelection,restoreSplit(patch,hasRows:!rows.isEmpty),
              rows.indices.contains(value.anchor),rows.indices.contains(value.end) else {return nil}
        for endpoint in [value.anchor,value.end] {
            guard (value.right ? rows[endpoint].right : rows[endpoint].left) != nil else {return nil}
        }
        guard !rows[value.range].contains(where:{$0.header != nil}) else {return nil}
        return value
    }

    func restoreSplit(_ patch:String,hasRows:Bool)->Bool {
        split == true && diff && visual == nil && hasRows && matches(patch)
    }

    static func valid(_ path:String) -> Bool {
        path.utf8.count <= 4096 && WorkspacePath.allows(path)
    }
    var valid:Bool {
        if let worktree,UUID(uuidString:worktree) == nil {return false}
        guard !host.isEmpty,expanded.count <= 256,expanded.allSatisfy(Self.valid),
              x.isFinite,y.isFinite,(0...100_000_000).contains(x),(0...100_000_000).contains(y) else {return false}
        if path.isEmpty {return selection == nil && digest == nil}
        return Self.valid(path) && digest?.count == 32
    }
    func matches(_ text:String)->Bool {
        digest == QuoteSource(path:path,diff:diff,content:text).digest
    }
    func range(in text:String)->Range<String.Index>? {
        guard let selection,selection.location >= 0,selection.length > 0,
              selection.location <= text.utf16.count,selection.length <= text.utf16.count-selection.location,
              matches(text) else {return nil}
        return Range(selection,in:text)
    }
}

extension Notebook {
    // Only restore artifacts from the selected conversation before Rex is available.
    // File paths, selections and terminal state still require a verified host.
    func savedPages(_ session:LocalSession,history:History) throws -> ReaderState.Pages {
        guard let branch = history.current else {return .init()}
        let db = try Connection(url)
        guard let json = try db.run("""
            SELECT r.state FROM branch_readers r JOIN local_sessions s ON s.id=r.session
            JOIN local_spaces w ON s.space=w.id JOIN takt_branches b ON b.id=r.branch AND b.scope=s.scope
            WHERE s.id=? AND s.scope=? AND w.path=? AND r.branch=? AND s.deleted IS NULL AND w.deleted IS NULL
            """,[session.id,session.scope,session.path,branch.id]).first?.first,
              let state = try? JSONDecoder().decode(ReaderState.self,from:Data(json.utf8)),
              state.valid,state.worktree == history.alternative?.id else {return .init()}
        return state.pages(in:history.messages)
    }

    func saveReader(_ state:ReaderState,session:LocalSession,branch:String? = nil) throws {
        guard state.valid else {return}
        let db = try Connection(url)
        try db.run("PRAGMA foreign_keys=ON")
        let json = String(decoding:try JSONEncoder().encode(state),as:UTF8.self)
        if let branch {
            try db.run("""
                INSERT OR REPLACE INTO branch_readers(session,branch,state)
                SELECT s.id,b.id,? FROM local_sessions s JOIN local_spaces w ON s.space=w.id
                JOIN takt_branches b ON b.scope=s.scope
                WHERE s.id=? AND s.scope=? AND w.path=? AND b.id=? AND s.deleted IS NULL AND w.deleted IS NULL
                  AND COALESCE((SELECT token FROM branch_worktrees WHERE branch=b.id),'')=?
                """,[json,session.id,session.scope,session.path,branch,state.worktree ?? ""])
            return
        }
        guard state.worktree == nil else {return}
        try db.run("""
            INSERT OR REPLACE INTO session_readers(session,state)
            SELECT s.id,? FROM local_sessions s JOIN local_spaces w ON s.space=w.id
            WHERE s.id=? AND s.scope=? AND w.path=? AND s.deleted IS NULL AND w.deleted IS NULL
            """,[json,session.id,session.scope,session.path])
    }
    func readerState(_ session:LocalSession,host:String,branch:String? = nil,worktree:String? = nil) throws -> ReaderState? {
        let db = try Connection(url)
        if let branch {
            guard try !db.run("""
                SELECT 1 FROM takt_branches b LEFT JOIN branch_worktrees t ON t.branch=b.id
                WHERE b.id=? AND b.scope=? AND COALESCE(t.token,'')=?
                AND (t.branch IS NULL OR (t.host=? AND t.workspace=?))
                """,[branch,session.scope,worktree ?? "",host,session.path]).isEmpty else {return nil}
            if try !db.run("SELECT 1 FROM branch_readers WHERE session=? LIMIT 1",[session.id]).isEmpty {
                guard let json = try db.run("""
                    SELECT r.state FROM branch_readers r JOIN local_sessions s ON s.id=r.session
                    JOIN local_spaces w ON s.space=w.id
                    WHERE s.id=? AND s.scope=? AND w.path=? AND r.branch=? AND s.deleted IS NULL AND w.deleted IS NULL
                    """,[session.id,session.scope,session.path,branch]).first?.first,
                      let state = try? JSONDecoder().decode(ReaderState.self,from:Data(json.utf8)),
                      state.valid,state.host == host,state.worktree == worktree else {return nil}
                return state
            }
        }
        guard worktree == nil,let json = try db.run("""
            SELECT r.state FROM session_readers r JOIN local_sessions s ON s.id=r.session
            JOIN local_spaces w ON s.space=w.id
            WHERE s.id=? AND s.scope=? AND w.path=? AND s.deleted IS NULL AND w.deleted IS NULL
            """,[session.id,session.scope,session.path]).first?.first,
              let state = try? JSONDecoder().decode(ReaderState.self,from:Data(json.utf8)),
              state.valid,state.host == host,state.worktree == nil else {return nil}
        return state
    }
}

private extension Connection {
    // Called inside the library write transaction. Keep a workspace intact if
    // any of its children is still protected, even when the parent expired.
    func collectTrash() throws {
        let tables = Set(try run("SELECT name FROM sqlite_master WHERE type='table'").map{$0[0]})
        try run("""
          CREATE TEMP TABLE expired_spaces AS SELECT id,path FROM local_spaces
          WHERE datetime(deleted,'+30 days') <= CURRENT_TIMESTAMP
          """)
        try run("""
          CREATE TEMP TABLE expired_sessions AS SELECT id,space,scope FROM local_sessions
          WHERE datetime(deleted,'+30 days') <= CURRENT_TIMESTAMP
             OR (deleted IS NULL AND space IN (SELECT id FROM expired_spaces))
          """)
        if tables.contains("agent_runs") {
            try run("""
              DELETE FROM expired_sessions WHERE scope IN (
                SELECT b.scope FROM agent_runs r JOIN takt_messages m ON m.id=r.question
                JOIN takt_branches b ON b.id=m.origin WHERE r.outcome='pending')
              """)
        }
        try run("""
          DELETE FROM expired_sessions WHERE space IN (
            SELECT space FROM local_sessions WHERE space IN (SELECT id FROM expired_spaces)
              AND id NOT IN (SELECT id FROM expired_sessions))
          """)
        try run("""
          DELETE FROM expired_spaces WHERE id IN (
            SELECT space FROM local_sessions WHERE id NOT IN (SELECT id FROM expired_sessions))
          """)
        if try run("SELECT id FROM expired_spaces UNION ALL SELECT id FROM expired_sessions LIMIT 1").isEmpty {return}
        let scopes = "SELECT scope FROM expired_sessions"
        if tables.contains("takt_branches") {
            // Branch heads and message origins form a cycle. SQLite must verify
            // all remaining references at commit, including cross-scope links.
            try run("PRAGMA defer_foreign_keys=ON")
            try run("CREATE TEMP TABLE expired_branches AS SELECT id FROM takt_branches WHERE scope IN ("+scopes+")")
            let branches = "SELECT id FROM expired_branches"
            let messages = "SELECT id FROM takt_messages WHERE origin IN ("+branches+")"
            if tables.contains("agent_runs") {
                let runs = "SELECT id FROM agent_runs WHERE question IN ("+messages+")"
                for table in ["codex_threads","pi_sessions","approvals"] where tables.contains(table) {
                    try run("DELETE FROM "+table+" WHERE run_id IN ("+runs+")")
                }
                try run("DELETE FROM agent_runs WHERE question IN ("+messages+")")
            }
            if tables.contains("visual_versions") {
                try run("DELETE FROM visual_versions WHERE message IN ("+messages+")")
            }
            for table in ["branch_worktrees","composer_drafts"] where tables.contains(table) {
                try run("DELETE FROM "+table+" WHERE branch IN ("+branches+")")
            }
            try run("DELETE FROM takt_merges WHERE source IN ("+branches+") AND destination IN ("+branches+")")
            try run("DELETE FROM takt_active WHERE scope IN ("+scopes+")")
            try run("DELETE FROM takt_messages WHERE origin IN ("+branches+")")
            try run("DELETE FROM takt_branches WHERE scope IN ("+scopes+")")
        }
        if tables.contains("pilot_notes") {
            try run("DELETE FROM pilot_notes WHERE ('local:' || workspace) IN ("+scopes+")")
        }
        try run("DELETE FROM local_sessions WHERE id IN (SELECT id FROM expired_sessions)")
        try run("DELETE FROM remote_spaces WHERE key IN (SELECT path FROM expired_spaces)")
        try run("DELETE FROM local_spaces WHERE id IN (SELECT id FROM expired_spaces)")
    }
}

extension Notebook {
    func localTerminal(_ session:LocalSession) throws -> Snapshot? {
        let db = try Connection(url)
        guard let row = try db.run("""
            SELECT t.host,t.session,t.block FROM local_spaces s
            LEFT JOIN local_terminals t ON s.id=t.space
            WHERE s.id=? AND s.path=? AND s.deleted IS NULL AND substr(s.path,1,1)='/'
            """,[session.space,session.path]).first else {throw Failure("ローカルの作業場所が変わりました。")}
        guard row != ["","",""] else {return nil}
        guard row.allSatisfy({!$0.isEmpty}) else {throw Failure("保存済みの端末を特定できません。")}
        return Snapshot(host:row[0],sessions:[],session:row[1],block:row[2],remoteCount:0)
    }
    func rememberLocalTerminal(_ terminal:Snapshot,for session:LocalSession) throws {
        let db = try Connection(url)
        guard terminal.sameTerminal(as:terminal),try !db.run("""
            INSERT INTO local_terminals(space,host,session,block)
            SELECT id,?,?,? FROM local_spaces
            WHERE id=? AND path=? AND deleted IS NULL AND substr(path,1,1)='/'
            ON CONFLICT(space) DO UPDATE SET host=excluded.host,session=excluded.session,block=excluded.block
            RETURNING space
            """,[terminal.host,terminal.session,terminal.block,session.space,session.path]).isEmpty
        else {throw Failure("ローカル端末を保存できませんでした。")}
    }
}
