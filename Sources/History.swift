import Foundation
import SQLite3

enum BranchPurpose:String,CaseIterable,Sendable {
    case ask, explore, review, alternative
    var label:String {
        switch self {
        case .ask: "質問"
        case .explore: "調査"
        case .review: "レビュー"
        case .alternative: "別案"
        }
    }
    static func prepare(_ db:Connection) throws {
        try db.run("""
            CREATE TABLE IF NOT EXISTS branch_purposes(
                branch TEXT PRIMARY KEY REFERENCES takt_branches ON DELETE CASCADE,
                purpose TEXT NOT NULL CHECK(purpose IN ('ask','explore','review','alternative')))
            """)
    }
}

struct ThreadNode: Identifiable, Equatable {
    let id, title, parent, head, fork: String
    var purpose:BranchPurpose? = nil
}
struct Message: Identifiable {
    let id, body, origin, role: String
}
struct ComposerDraft:Equatable {
    let text:String
    let tray:ContextTray
    var quote:String {tray.text}
    init(text:String,tray:ContextTray) {self.text=text;self.tray=tray}
    init(text:String,quote:String) {
        self.text=text
        var items = ContextTray()
        items.add(quote)
        tray=items
    }
    var message:String {[quote,text].filter{!$0.isEmpty}.joined(separator:"\n\n")}
}
struct History {
    var alreadyMerged = false
    var lastMergedHead:String?
    var alternative:Alternative? = nil
    var saved:ComposerDraft? = nil
    var branches: [ThreadNode] = []
    var current: ThreadNode?
    var messages: [Message] = []
    var runs:[String:RunRecord] = [:]

    var terminalHistory:[RunRecord] {
        guard let current else {return []}
        return Array(messages.reversed().lazy.filter{$0.origin == current.id}
            .compactMap{runs[$0.id]}.filter{!$0.commands.isEmpty}.prefix(20))
    }

    func terminalQuestion(runID:String)->String? {
        guard let current else {return nil}
        return messages.last(where:{$0.origin == current.id && runs[$0.id]?.id == runID})?.id
    }
    var lastFailedCommandRun:String? {
        guard let current else {return nil}
        for note in messages.reversed() where note.origin == current.id {
            guard let run = runs[note.id],run.commands.contains(where:{$0.status == .failed}) else {continue}
            return run.id
        }
        return nil
    }

    func latestConflictFiles(host:String,root:String,session:String)->[String] {
        guard let branch = current else {return []}
        for note in messages.reversed() where note.origin == branch.id {
            guard let run = runs[note.id],run.recheckFailed else {continue}
            // Never fall through to an older incident when the latest scope has changed.
            return run.conflictFiles(host:host,root:root,session:session)
        }
        return []
    }
    var recipient:Harness?
    var readingMessage:String? = nil
    var trail = BranchTrail()
    var collapsed:Set<String> = []
    var previousMerge:String? {
        guard let last = messages.last,last.role == "merge",last.origin == current?.id,
              last.id == current?.head,!last.body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return nil}
        return last.body
    }
    var latestMerge:String? {
        guard let current,messages.last?.id == current.head,
              let entry = messages.last(where:{$0.origin == current.id && $0.role == "merge"}),
              !entry.body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return nil}
        return entry.body
    }
    func partialExcerpt(_ question:String)->MessageExcerpt? {
        guard let run = runs[question],messages.contains(where:{$0.id == question && $0.origin == current?.id}) else {return nil}
        return MessageExcerpt(question:question,run:run)
    }
    var lastPartial:MessageExcerpt? {
        for note in messages.reversed() where note.origin == current?.id {
            if let run = runs[note.id],let excerpt = MessageExcerpt(question:note.id,run:run) {return excerpt}
        }
        return nil
    }
    var previousAnswer:ContextTray.Item? {
        guard let last = messages.last, Harness(rawValue:last.role) != nil else {return nil}
        return MessageExcerpt(last).quote(nil)
    }
    var forkContext:String? {
        guard let branch = current,!branch.parent.isEmpty,!branch.fork.isEmpty,
              let end = messages.firstIndex(where:{$0.id == branch.fork}) else {return nil}
        let last = messages[end]
        guard ["user","instruction","Codex","Pi","merge"].contains(last.role) else {return nil}
        var start = end
        if last.role == "instruction" || Harness(rawValue:last.role) != nil {
            var i = end
            while i > 0 {
                i -= 1
                guard messages[i].origin == last.origin else {break}
                if messages[i].role == "user" {start = i;break}
                if messages[i].role != "instruction" {break}
            }
        }
        let body = messages[start...end].map { message in
            let role = message.role == "instruction" ? "追加指示" : message.role
            return role+" · "+message.body
        }.joined(separator:"\n\n")
        guard body.count <= 20_000 else {return nil}
        return body
    }
    var recentContext:String {
        let entries = messages.filter{["user","instruction","Codex","Pi","merge"].contains($0.role)}
        let text = entries.suffix(12).map{($0.role == "instruction" ? "user（追加指示）":$0.role)+" · "+$0.body}
            .joined(separator:"\n\n")
        return String(text.suffix(20_000))
    }
    var parent: ThreadNode? { branches.first { $0.id == current?.parent } }
    enum Action {
        case saveDraft(ThreadNode,ComposerDraft?,ComposerDraft?)
        case isolate(ThreadNode,Alternative)
        case recipient(ThreadNode,Harness?,Harness?)
        case reveal(ThreadNode)
        case fold(ThreadNode,String,Bool)
        case open, select(String), append(ThreadNode,String,String)
        case begin(ThreadNode,String,String,Harness,String,Bool,choice:PiChoice? = nil,verifyRecipient:Bool = false,editLocation:(host:String,root:String)? = nil)
        case recover(ThreadNode,String,String,HarnessLink,String,Harness = .codex,String = "")
        case acknowledgeInterrupted(ThreadNode,String)
        case finish(ThreadNode,String,String,RunOutcome,commands:[ExecutionLog.Receipt] = [])
        case fork(ThreadNode,String,String,BranchPurpose? = nil,partial:(MessageExcerpt,String)? = nil)
        case merge(ThreadNode,ThreadNode,String)
    }
}

final class Connection {
    func prepareConversation() throws {
        try run("CREATE TABLE IF NOT EXISTS takt_branches(id TEXT PRIMARY KEY, scope TEXT NOT NULL, title TEXT NOT NULL, parent TEXT REFERENCES takt_branches, head TEXT REFERENCES takt_messages, fork TEXT REFERENCES takt_messages)")
        try run("CREATE TABLE IF NOT EXISTS takt_messages(id TEXT PRIMARY KEY, origin TEXT NOT NULL REFERENCES takt_branches, parent TEXT REFERENCES takt_messages, role TEXT NOT NULL, body TEXT NOT NULL, created TEXT DEFAULT CURRENT_TIMESTAMP)")
        try run("""
            CREATE TABLE IF NOT EXISTS branch_recipients(
                branch TEXT PRIMARY KEY REFERENCES takt_branches ON DELETE CASCADE,
                agent TEXT NOT NULL CHECK(agent IN ('Codex','Pi')))
            """)
        try run("CREATE TABLE IF NOT EXISTS takt_active(scope TEXT PRIMARY KEY, branch TEXT NOT NULL REFERENCES takt_branches)")
    }

    private(set) var db: OpaquePointer?
    init(_ url:URL) throws {
        guard sqlite3_open(url.path,&db) == SQLITE_OK else {
            sqlite3_close(db); db = nil
            throw Failure("会話 DB を開けません。")
        }
        sqlite3_busy_timeout(db,2000)
        try run("PRAGMA trusted_schema=OFF")
        guard try run("PRAGMA user_version") == [["0"]] else {
            throw Failure("この DB は別のバージョンの Takt が必要です。")
        }
    }
    deinit { sqlite3_close(db) }
    @discardableResult
    func run(_ sql:String,_ args:[String] = []) throws -> [[String]] {
        var statement: OpaquePointer?
        defer {sqlite3_finalize(statement)}
        func check(_ status:Int32) throws {
            guard status == SQLITE_OK else {throw Failure(String(cString:sqlite3_errmsg(db)))}
        }
        try check(sqlite3_prepare_v2(db,sql,-1,&statement,nil))
        for (i,value) in args.enumerated() {
            try check(sqlite3_bind_text(statement,Int32(i+1),value,Int32(value.utf8.count),unsafeBitCast(-1,to:sqlite3_destructor_type.self)))
        }
        var rows = [[String]]()
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE {return rows}
            guard status == SQLITE_ROW else {throw Failure(String(cString:sqlite3_errmsg(db)))}
            rows.append((0..<sqlite3_column_count(statement)).map { col in
                guard let bytes = sqlite3_column_text(statement,col) else {return ""}
                return String(decoding:UnsafeBufferPointer(start:bytes,count:Int(sqlite3_column_bytes(statement,col))),as:UTF8.self)
            })
        }
    }
}

extension Notebook {
    func history(_ path:String,_ action:History.Action = .open, session:LocalSession? = nil) throws -> History {
        guard !path.isEmpty else {throw Failure("フォルダを選択してください。")}
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        let db = try Connection(url)
        try db.run("PRAGMA foreign_keys=ON")
        try db.run("PRAGMA journal_mode=WAL")
        try db.run("BEGIN IMMEDIATE")
        do {
            try db.run("CREATE TABLE IF NOT EXISTS pilot_notes(id INTEGER PRIMARY KEY, workspace TEXT NOT NULL, body TEXT NOT NULL)")
            try db.prepareConversation()
            try db.run("""
                CREATE TABLE IF NOT EXISTS branch_navigation(
                    branch TEXT PRIMARY KEY REFERENCES takt_branches ON DELETE CASCADE,
                    collapsed INTEGER NOT NULL DEFAULT 0,
                    child TEXT REFERENCES takt_branches ON DELETE SET NULL)
                """)
            try BranchPurpose.prepare(db)
            func recipient(_ id:String) throws -> Harness? {
                guard let row = try db.run("SELECT agent FROM branch_recipients WHERE branch=?",[id]).first else {return nil}
                return Harness(rawValue:row[0])
            }
            try db.run("CREATE TABLE IF NOT EXISTS conversation_positions(branch TEXT PRIMARY KEY REFERENCES takt_branches ON DELETE CASCADE,message TEXT NOT NULL)")
            try db.run("CREATE TABLE IF NOT EXISTS takt_merges(source TEXT REFERENCES takt_branches, destination TEXT REFERENCES takt_branches, source_head TEXT REFERENCES takt_messages, destination_head TEXT REFERENCES takt_messages, message TEXT UNIQUE REFERENCES takt_messages, UNIQUE(source,destination,source_head))")
            try db.run("CREATE TABLE IF NOT EXISTS composer_drafts(branch TEXT PRIMARY KEY REFERENCES takt_branches, body TEXT NOT NULL, quote TEXT NOT NULL)")
            try db.run("""
                CREATE TABLE IF NOT EXISTS draft_context(
                  branch TEXT NOT NULL REFERENCES composer_drafts(branch) ON DELETE CASCADE,
                  position INTEGER NOT NULL, excerpt TEXT NOT NULL, pinned INTEGER NOT NULL,
                  PRIMARY KEY(branch,position))
                """)
            try db.run("""
                CREATE TABLE IF NOT EXISTS draft_sources(
                  branch TEXT NOT NULL, position INTEGER NOT NULL, source TEXT NOT NULL,
                  PRIMARY KEY(branch,position),
                  FOREIGN KEY(branch,position) REFERENCES draft_context(branch,position) ON DELETE CASCADE)
                """)
            try db.run("""
                CREATE TABLE IF NOT EXISTS draft_previews(
                  branch TEXT NOT NULL, position INTEGER NOT NULL, preview TEXT NOT NULL,
                  PRIMARY KEY(branch,position),
                  FOREIGN KEY(branch,position) REFERENCES draft_context(branch,position) ON DELETE CASCADE)
                """)
            func save(_ draft:ComposerDraft,_ id:String) throws {
                try db.run("INSERT OR REPLACE INTO composer_drafts VALUES(?,?,?)",[id,draft.text,draft.quote])
                for (position,item) in draft.tray.items.enumerated() {
                    try db.run("INSERT INTO draft_context VALUES(?,?,?,?)",[id,String(position),item.text,item.pinned ? "1":"0"])
                    if let preview = item.preview {
                        let data = try JSONEncoder().encode(preview)
                        try db.run("INSERT INTO draft_previews VALUES(?,?,?)",[id,String(position),String(decoding:data,as:UTF8.self)])
                    }
                    if let source = item.source {
                        let data = try JSONEncoder().encode(source)
                        try db.run("INSERT INTO draft_sources VALUES(?,?,?)",[id,String(position),String(decoding:data,as:UTF8.self)])
                    }
                }
            }
            func saved(_ id:String) throws -> ComposerDraft? {
                guard let row = try db.run("SELECT body,quote FROM composer_drafts WHERE branch=?",[id]).first else {return nil}
                let parts = try db.run("SELECT excerpt,pinned,source,preview FROM draft_context LEFT JOIN draft_sources USING(branch,position) LEFT JOIN draft_previews USING(branch,position) WHERE branch=? ORDER BY position",[id])
                guard !parts.isEmpty else {return ComposerDraft(text:row[0],quote:row[1])}
                var tray = ContextTray()
                for part in parts {
                    let source = part[2].isEmpty ? nil : try JSONDecoder().decode(QuoteSource.self,from:Data(part[2].utf8))
                    let preview = part[3].isEmpty ? nil : try JSONDecoder().decode(PreviewReference.self,from:Data(part[3].utf8))
                    tray.add(part[0],pinned:part[1]=="1",source:source,preview:preview)
                }
                guard tray.text.utf8.elementsEqual(row[1].utf8) else {throw Failure("保存した引用を復元できません。")}
                return ComposerDraft(text:row[0],tray:tray)
            }
            func consume(_ id:String,_ message:String) throws {
                if let draft = try saved(id),draft.message.utf8.elementsEqual(message.utf8) {
                    var pins = draft.tray
                    pins.consume()
                    if !pins.items.isEmpty {
                        try save(ComposerDraft(text:"",tray:pins),id)
                        return
                    }
                    try db.run("DELETE FROM composer_drafts WHERE branch=?",[id])
                }
            }
            try db.run("""
                CREATE TABLE IF NOT EXISTS branch_worktrees(
                  branch TEXT PRIMARY KEY REFERENCES takt_branches, token TEXT UNIQUE NOT NULL,
                  host TEXT NOT NULL,workspace TEXT NOT NULL)
                """)
            func alternative(_ id:String) throws -> Alternative? {
                try db.run("SELECT token,host,workspace FROM branch_worktrees WHERE branch=?",[id]).first.map {
                    Alternative(id:$0[0],host:$0[1],workspace:$0[2],branch:id)
                }
            }
            try db.createLedger()
            try db.createVisuals()
            let scope = session?.scope ?? ("local:"+path)
            if let session {
                guard session.path == path, try !db.run("SELECT 1 FROM local_sessions s JOIN local_spaces w ON s.space=w.id WHERE s.id=? AND w.path=? AND s.scope=? AND s.deleted IS NULL AND w.deleted IS NULL",[session.id,path,scope]).isEmpty else {throw Failure("セッションを再選択してください。")}
            }
            let stale = Failure("会話が変更されました。更新してからもう一度確認してください。")
            func branches() throws -> [ThreadNode] {
                try db.run("SELECT b.id,b.title,b.parent,b.head,b.fork,p.purpose FROM takt_branches b LEFT JOIN branch_purposes p ON p.branch=b.id WHERE b.scope=? ORDER BY b.rowid",[scope])
                    .map {ThreadNode(id:$0[0],title:$0[1],parent:$0[2],head:$0[3],fork:$0[4],purpose:BranchPurpose(rawValue:$0[5]))}
            }
            func append(_ branch:String,_ text:String,_ role:String) throws -> String {
                let id = UUID().uuidString
                try db.run("INSERT INTO takt_messages(id,origin,parent,role,body) SELECT ?,id,head,?,? FROM takt_branches WHERE scope=? AND id=?",[id,role,text,scope,branch])
                try db.run("UPDATE takt_branches SET head=? WHERE id=? AND scope=?",[id,branch,scope])
                return id
            }
            // Preserve the original question as an immutable fork point. The
            // receipt and its message belong to the same run, even after a crash.
            func appendInstructions(_ id:String,branch:String) throws {
                let accepted = try db.run("""
                    SELECT i.body FROM run_instructions i JOIN agent_runs r ON i.run_id=r.id
                    WHERE r.id=? AND r.outcome IN ('pending','unresolved') AND i.state='accepted' ORDER BY i.rowid
                    """,[id])
                for row in accepted {_ = try append(branch,row[0],"instruction")}
            }
            func chain(_ node:ThreadNode) throws -> [Message] {
                try db.run("""
                WITH RECURSIVE history(id,parent,origin,body,role,n) AS (
                  SELECT id,parent,origin,body,role,0 FROM takt_messages WHERE id=?
                  UNION ALL SELECT m.id,m.parent,m.origin,m.body,m.role,h.n+1
                  FROM takt_messages m JOIN history h ON m.id=h.parent
                ) SELECT h.id,h.body,h.origin,h.role FROM history h JOIN takt_branches b ON b.id=h.origin
                WHERE b.scope=? ORDER BY n DESC
                """,[node.head,scope]).map {Message(id:$0[0],body:$0[1],origin:$0[2],role:$0[3])}
            }
            var active = try db.run("SELECT branch FROM takt_active WHERE scope=?",[scope]).first?.first ?? ""
            if active.isEmpty {
                active = UUID().uuidString
                try db.run("INSERT INTO takt_branches(id,scope,title) VALUES(?,?,'メイン')",[active,scope])
                for row in try db.run("SELECT body FROM pilot_notes WHERE workspace=? AND CAST(? AS INTEGER)=1 ORDER BY id",[path,scope == "local:"+path ? "1":"0"]) {
                    _ = try append(active,row[0],"memo")
                }
                try db.run("INSERT INTO takt_active VALUES(?,?)",[scope,active])
            }
            let list = try branches()
            guard let current = list.first(where:{$0.id == active}) else {throw stale}
            switch action {
            case .open: break
            case .recipient(let expected,let old,let new):
                guard current == expected,try recipient(active) == old else {throw stale}
                if let new {
                    try db.run("INSERT OR REPLACE INTO branch_recipients VALUES(?,?)",[active,new.rawValue])
                } else {
                    try db.run("DELETE FROM branch_recipients WHERE branch=?",[active])
                }
            case .reveal(let expected):
                guard current == expected else {throw stale}
                var path = BranchTrail()
                let parents = path.remember(History(branches:list,current:current))
                for id in parents.union([current.id]) {
                    try db.run("UPDATE branch_navigation SET collapsed=0 WHERE branch=? AND collapsed=1",[id])
                }
            case .fold(let expected,let id,let folded):
                guard expected == current,list.contains(where:{$0.id == id}),
                      list.contains(where:{$0.parent == id}) else {throw stale}
                try db.run("""
                    INSERT INTO branch_navigation(branch,collapsed) VALUES(?,?)
                    ON CONFLICT(branch) DO UPDATE SET collapsed=excluded.collapsed
                    """,[id,folded ? "1":"0"])
            case .isolate(let expected,let tree):
                guard current == expected,!current.parent.isEmpty,current.id == tree.branch,
                      try alternative(current.id) == nil else {throw stale}
                try tree.validate(host:tree.host,workspace:path)
                try db.run("INSERT INTO branch_worktrees VALUES(?,?,?,?)",[active,tree.id,tree.host,path])
            case .saveDraft(let expected,let prior,let next):
                guard current == expected,try saved(active) == prior else {throw stale}
                if let next {
                    guard !next.message.isEmpty,next.message.utf8.count <= 1_000_000 else {throw Failure("空の下書き、または 1 MB を超える下書きは保存できません。")}
                    try save(next,active)
                } else {
                    try db.run("DELETE FROM composer_drafts WHERE branch=?",[active])
                }
            case .select(let id):
                guard list.contains(where:{$0.id == id}) else {throw stale}
                active = id
            case .append(let expected,let body,let role):
                guard current == expected else {throw stale}
                _ = try append(active,body,role)
                if role == "memo" {try consume(active,body)}
            case .begin(let expected,let id,let text,let agent,let rex,let editing,let choice,let verifyRecipient,let editLocation):
                guard current == expected else {throw stale}
                if verifyRecipient,try recipient(active) != agent {throw Failure("宛先が変更されました。会話を更新して再確認してください。")}
                if editing {
                    if !path.hasPrefix("/") {
                        guard session != nil,current.parent.isEmpty,
                              let data = try db.run("SELECT data FROM remote_spaces WHERE key=?",[path]).first?.first,
                              let folder = try? JSONDecoder().decode(RemoteFolder.self,from:Data(data.utf8)),
                              folder.key == path,RemoteFolder.valid(folder.path) else {throw stale}
                    }
                    if !current.parent.isEmpty {
                        guard let tree = try alternative(active) else {throw stale}
                        try tree.validate(host:tree.host,workspace:path)
                    }
                }
                let question = try append(active,text,"user")
                try consume(active,text)
                try db.run("INSERT INTO agent_runs(id,question,agent,rex_session,editing) VALUES(?,?,?,?,?)",
                           [id,question,agent.rawValue,rex,editing ? "1":"0"])
                if editing,let location = editLocation {
                    guard !location.host.isEmpty,location.root.hasPrefix("/") else {throw stale}
                    try db.run("INSERT INTO edit_locations(run_id,host,cwd) VALUES(?,?,?)",
                               [id,location.host,location.root])
                }
                if let choice {
                    guard agent == .pi,!choice.host.isEmpty,choice.cwd.hasPrefix("/") else {throw stale}
                    try db.run("INSERT INTO pi_model_choices(run_id,host,cwd,provider,model) VALUES(?,?,?,?,?)",
                               [id,choice.host,choice.cwd,choice.model.provider,choice.model.id])
                }
            case .recover(let expected,let id,let rex,let link,let text,let agent,let leaf):
                guard current == expected,!text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                      try !db.run("""
                        SELECT 1 FROM agent_runs r JOIN \(agent.linkTable) t ON t.run_id=r.id
                        JOIN takt_messages m ON m.id=r.question
                        WHERE r.id=? AND r.agent=? AND r.rex_session=? AND m.origin=?
                          AND t.host=? AND t.cwd=? AND t.thread_id=? AND t.turn_id=?
                          AND ((r.outcome IN ('pending','unresolved') AND r.question=?) OR
                               (r.outcome IN ('cancelled','unknown') AND r.reply=?))
                        """,[id,agent.rawValue,rex,active,link.host,link.cwd,link.thread,link.turn,current.head,current.head]).isEmpty
                else {throw stale}
                if agent == .pi {
                    guard !leaf.isEmpty,!leaf.hasPrefix("pending:"),link.turn.hasPrefix("pending:") || leaf == link.turn else {throw stale}
                    try db.run("UPDATE pi_sessions SET turn_id=? WHERE run_id=?",[leaf,id])
                }
                try appendInstructions(id,branch:active)
                let reply = try append(active,text,agent.rawValue)
                try db.run("UPDATE agent_runs SET reply=?,outcome='completed',ended=CURRENT_TIMESTAMP,draft='' WHERE id=?",[reply,id])
            case .acknowledgeInterrupted(let expected,let id):
                guard current == expected,
                      let question = try db.run("SELECT question FROM agent_runs WHERE id=?",[id]).first?.first,
                      try chain(current).contains(where:{$0.origin == active && $0.id == question})
                else {throw stale}
                try db.run("""
                    UPDATE agent_runs SET outcome='unresolved'
                    WHERE id=? AND outcome='pending' AND reply IS NULL
                    """,[id])
                guard try db.run("SELECT changes()") == [["1"]] else {throw stale}
            case .finish(let expected,let id,let text,let outcome,let commands):
                guard current == expected,
                      let agent = try db.run("SELECT agent FROM agent_runs WHERE id=? AND question=? AND outcome='pending'",[id,current.head]).first?.first else {throw stale}
                try appendInstructions(id,branch:active)
                // UI progress may lag the durable protocol checkpoint on disconnect.
                if !commands.isEmpty,try db.run("SELECT 1 FROM command_history WHERE run_id=? LIMIT 1",[id]).isEmpty {
                    try db.recordCommands(commands,runID:id)
                }
                let reply = try append(active,text,outcome == .completed ? agent : "status")
                try db.run("""
                    UPDATE agent_runs SET reply=?,outcome=?,ended=CURRENT_TIMESTAMP,
                    draft=CASE WHEN ?='completed' THEN '' ELSE draft END WHERE id=?
                    """,[reply,outcome.rawValue,outcome.rawValue,id])
            case .fork(let expected,let point,let title,let purpose,let partial):
                guard current == expected, try chain(current).contains(where:{$0.id == point}) else {throw stale}
                active = UUID().uuidString
                try db.run("INSERT INTO takt_branches VALUES(?,?,?,?,?,?)",[active,scope,title,current.id,point,point])
                if let purpose {try db.run("INSERT INTO branch_purposes VALUES(?,?)",[active,purpose.rawValue])}
                try db.run("INSERT INTO branch_recipients SELECT ?,agent FROM branch_recipients WHERE branch=?",[active,current.id])
                if let (excerpt,quote) = partial {
                    guard let id = excerpt.partialRun,excerpt.id == point,!quote.isEmpty,quote.utf8.count <= 1_000_000,
                          let row = try db.run("SELECT draft FROM agent_runs WHERE id=? AND question=? AND outcome IN ('cancelled','unknown','unresolved')",[id,point]).first,
                          row[0].utf8.elementsEqual(excerpt.text.utf8) else {throw stale}
                    try save(ComposerDraft(text:"",quote:quote),active)
                }
            case .merge(let source,let destination,let summary):
                guard current == source, source.parent == destination.id, list.contains(destination),
                      source.head != source.fork, !summary.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {throw stale}
                guard try db.run("SELECT 1 FROM takt_merges WHERE source=? AND source_head=?",[source.id,source.head]).isEmpty else {
                    throw Failure("この内容はすでに合流済みです。")
                }
                active = destination.id
                let id = try append(active,summary,"merge")
                try db.run("INSERT INTO takt_merges VALUES(?,?,?,?,?)",[source.id,active,source.head,destination.head,id])
            }
            try db.run("UPDATE takt_active SET branch=? WHERE scope=?",[active,scope])
            let updated = try branches()
            guard let selected = updated.first(where:{$0.id == active}) else {throw stale}
            let messages = try chain(selected)
            let mergedHeads = Set(try db.run("SELECT source_head FROM takt_merges WHERE source=? AND destination=?",[active,selected.parent]).map{$0[0]})
            let boundary = messages.last(where:{$0.origin == active && mergedHeads.contains($0.id)})?.id
            var result = History(alreadyMerged:boundary == selected.head,lastMergedHead:boundary,alternative:try alternative(active),saved:try saved(active),branches:updated,current:selected,messages:messages,runs:try db.records(selected))
            result.recipient = try recipient(active)
            let nodes = Dictionary(uniqueKeysWithValues:updated.map{($0.id,$0)})
            for row in try db.run("""
                SELECT n.branch,n.collapsed,n.child FROM branch_navigation n
                JOIN takt_branches b ON b.id=n.branch WHERE b.scope=?
                """,[scope]) {
                if row[1] == "1" {result.collapsed.insert(row[0])}
                if nodes[row[2]]?.parent == row[0] {result.trail.children[row[0]] = row[2]}
            }
            if current.id != selected.id {
                let prior = result.trail.children
                result.trail.remember(History(branches:list,current:current))
                let opened = result.trail.remember(History(branches:updated,current:selected))
                result.collapsed.subtract(opened)
                for (parent,child) in result.trail.children where prior[parent] != child || opened.contains(parent) {
                    try db.run("""
                        INSERT INTO branch_navigation(branch,collapsed,child) VALUES(?,?,?)
                        ON CONFLICT(branch) DO UPDATE SET collapsed=excluded.collapsed,child=excluded.child
                        """,[parent,result.collapsed.contains(parent) ? "1":"0",child])
                }
            }
            if let message = try db.run("SELECT message FROM conversation_positions WHERE branch=?",[active]).first?.first,
               result.messages.contains(where:{$0.id == message}) {result.readingMessage = message}
            try db.run("COMMIT")
            return result
        } catch {
            _ = try? db.run("ROLLBACK")
            throw error
        }
    }
}

struct MergeRange {
    let all:[Message]
    let additions:[Message]
    init(source:ThreadNode,messages:[Message],after head:String?) {
        let own = messages.filter{$0.origin == source.id}
        all = own
        if let head,let index = own.lastIndex(where:{$0.id == head}) {
            additions = Array(own.dropFirst(index+1))
        } else { additions = own }
    }
}

enum MergeMode:String,CaseIterable {
    case summary = "要約", decisions = "決定事項", selected = "選択発言", full = "全文", reference = "参照"
    func draft(source:ThreadNode,messages:[Message],selected ids:Set<String> = []) -> String {
        let own = messages.filter{$0.origin == source.id}
        switch self {
        case .summary:return own.last?.body ?? ""
        case .reference:return "参照 · "+source.title
        case .decisions,.selected,.full:
            let included = self == .full ? own : own.filter{ids.contains($0.id)}
            if included.isEmpty {return ""}
            if self == .decisions {return included.map{"• "+$0.body}.joined(separator:"\n")}
            return included.map{$0.speaker+"\n"+$0.body}.joined(separator:"\n\n")
        }
    }
}

extension Message {
    var speaker:String {
        switch role {
        case "user":"あなた"
        case "instruction":"あなた（追加指示）"
        case "memo":"メモ"
        case "merge":"合流"
        case "status":"実行状態"
        default:role
        }
    }
}

struct MergeSnapshot:Identifiable {
    let id,title:String
    let messages:[Message]
    func source(in history:History)->ThreadNode? {
        guard let last = messages.last,
              history.messages.contains(where:{$0.id == id && $0.role == "merge"}) else {return nil}
        return history.branches.first{$0.id == last.origin && !$0.parent.isEmpty}
    }
}

extension Notebook {
    func mergeSnapshot(_ message:String,session:LocalSession) throws -> MergeSnapshot {
        let db = try Connection(url)
        let rows = try db.run("""
            WITH RECURSIVE source(id,branch,parent,body,role,title,n) AS (
              SELECT m.id,m.origin,m.parent,m.body,m.role,b.title,0
              FROM takt_merges x JOIN takt_messages m ON m.id=x.source_head AND m.origin=x.source
              JOIN takt_branches b ON b.id=x.source AND b.parent=x.destination
              JOIN takt_branches d ON d.id=x.destination AND d.scope=b.scope
              JOIN local_sessions s ON s.scope=b.scope JOIN local_spaces w ON w.id=s.space
              WHERE x.message=? AND s.id=? AND s.scope=? AND s.deleted IS NULL AND w.deleted IS NULL
              UNION ALL
              SELECT p.id,p.origin,p.parent,p.body,p.role,c.title,c.n+1
              FROM source c JOIN takt_messages p ON p.id=c.parent AND p.origin=c.branch
            ) SELECT id,branch,body,role,title FROM source ORDER BY n DESC
            """,[message,session.id,session.scope])
        guard let row = rows.first else {throw Failure("合流元の発言を確認できません。")}
        return MergeSnapshot(id:message,title:row[4],messages:rows.map{Message(id:$0[0],body:$0[2],origin:$0[1],role:$0[3])})
    }
}

extension History {
    func orderedBranches(collapsed:Set<String> = []) -> [(ThreadNode,Int)] {
        let groups = Dictionary(grouping:branches,by:{$0.parent})
        var pending = (groups[""] ?? []).reversed().map{($0,0)}
        var visited = Set<String>()
        var result:[(ThreadNode,Int)] = []
        while let (node,depth) = pending.popLast() {
            guard visited.insert(node.id).inserted else {continue}
            result.append((node,depth))
            if !collapsed.contains(node.id),let children = groups[node.id] {
                pending.append(contentsOf:children.reversed().map{($0,depth+1)})
            }
        }
        return result
    }
}

struct BranchOutline {
    struct Row:Identifiable {
        let node:ThreadNode
        let depth:Int
        let hasChildren:Bool
        let guides:[Int]
        var hidden = 0
        var id:String {node.id}
    }
    let rows:[Row]
    let selection:String?

    init(_ history:History) {
        let outline = history.orderedBranches()
        let parents = Set(history.branches.map(\.parent))
        let last = Dictionary(grouping:history.branches,by:{$0.parent}).compactMapValues{$0.last?.id}
        var visible:[Row] = []
        var selected:String?
        var folded:Int?
        var guides:[Int] = []
        for (node,depth) in outline {
            if let folded,depth > folded {
                visible[visible.count-1].hidden += 1
                if node.id == history.current?.id {selected = visible.last?.id}
                continue
            }
            folded = history.collapsed.contains(node.id) ? depth:nil
            guides.removeAll{$0 >= depth}
            if depth > 0,last[node.parent] != node.id {guides.append(depth)}
            visible.append(Row(node:node,depth:depth,hasChildren:parents.contains(node.id),guides:guides))
            if node.id == history.current?.id {selected = node.id}
        }
        rows = visible
        selection = selected
    }
}

struct BranchTrail {
    fileprivate var children:[String:String] = [:]

    @discardableResult mutating func remember(_ history:History) -> Set<String> {
        guard let start = history.current else {return []}
        var node = start
        let nodes = Dictionary(history.branches.map{($0.id,$0)},uniquingKeysWith:{first,_ in first})
        var seen = Set([node.id])
        while !node.parent.isEmpty,let parent = nodes[node.parent],seen.insert(parent.id).inserted {
            children[parent.id] = node.id
            node = parent
        }
        seen.remove(start.id)
        return seen
    }

    func next(in history:History) -> ThreadNode? {
        guard let node = history.current,let id = children[node.id] else {return nil}
        return history.branches.first{$0.id == id && $0.parent == node.id}
    }
}

enum NavigationStep {
    static func adjacent<T:Equatable>(_ items:[T],current:T?,forward:Bool) -> T? {
        guard let current,let index = items.firstIndex(of:current) else {
            return forward ? items.first:items.last
        }
        let next = index + (forward ? 1:-1)
        return items.indices.contains(next) ? items[next]:nil
    }
}

extension Notebook {
    func saveConversationPosition(_ message:String?,branch:ThreadNode,session:LocalSession)throws {
        let db = try Connection(url)
        try db.run("PRAGMA foreign_keys=ON")
        try db.run("BEGIN IMMEDIATE")
        do {
            guard try !db.run("""
                SELECT 1 FROM takt_branches b JOIN local_sessions s ON b.scope=s.scope
                JOIN local_spaces w ON s.space=w.id
                WHERE b.id=? AND s.id=? AND s.scope=? AND w.path=?
                AND s.deleted IS NULL AND w.deleted IS NULL
                """,[branch.id,session.id,session.scope,session.path]).isEmpty
            else {throw Failure("会話の保存先が変わりました。")}
            if let message {
                guard try !db.run("""
                    WITH RECURSIVE chain(id) AS (
                        SELECT head FROM takt_branches WHERE id=?
                        UNION SELECT m.parent FROM takt_messages m JOIN chain c ON c.id=m.id
                    )
                    SELECT 1 FROM chain WHERE id=? LIMIT 1
                    """,[branch.id,message]).isEmpty else {throw Failure("この枝にない発言です。")}
                try db.run("INSERT OR REPLACE INTO conversation_positions VALUES(?,?)",[branch.id,message])
            } else {
                try db.run("DELETE FROM conversation_positions WHERE branch=?",[branch.id])
            }
            try db.run("COMMIT")
        } catch {
            _ = try? db.run("ROLLBACK")
            throw error
        }
    }
}
