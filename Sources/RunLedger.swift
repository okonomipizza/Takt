import Foundation
import Synchronization

enum RunOutcome:String {
    case completed, cancelled, unknown
}
enum EditDecision:String {
    case accept, decline, recheckFailed
    var label:String {
        switch self {
        case .accept:"今回のみ許可"
        case .decline:"拒否"
        case .recheckFailed:"承認時に対象の一致を確認できず拒否"
        }
    }
}

struct RunRecord:Identifiable {
    let id,agent,started,outcome,draft:String
    let editing:Bool
    var requestedModel:PiModel?
    var recoveryHead = ""
    var rexSession = ""
    var recovery:HarnessLink?
    var decisions:[String] = []
    var recheckFailed = false
    private(set) var conflictPaths:[String] = []
    private(set) var conflictHost = "", conflictRoot = ""

    mutating func recordConflict(_ targets:String,host:String,root:String,session:String) {
        recheckFailed = true
        conflictHost = host
        conflictRoot = root
        rexSession = session
        // approvals.targets stores one operation and control-free relative path per line.
        for line in targets.components(separatedBy:"\n") {
            guard let prefix = ["update · ","delete · ","add · "].first(where:{line.hasPrefix($0)}) else {continue}
            let path = String(line.dropFirst(prefix.count))
            if WorkspacePath.allows(path),!conflictPaths.contains(path) {conflictPaths.append(path)}
        }
    }

    func conflictFiles(host:String,root:String,session:String)->[String] {
        guard !host.isEmpty,!root.isEmpty,!session.isEmpty,host == conflictHost,
              root.utf8.elementsEqual(conflictRoot.utf8),session == rexSession else {return []}
        return conflictPaths
    }
    var usage:ExecutionLog.Usage?
    var commands:[ExecutionLog.Receipt] = []
    var instructions:[String] = []
    var commandSummary:String {
        let order:[ExecutionLog.Status] = [.failed,.declined,.unknown,.success]
        return order.compactMap { status -> String? in
            let count = commands.filter{$0.status == status}.count
            return count == 0 ? nil : status.rawValue+" "+String(count)
        }.joined(separator:" · ")
    }
    var needsCommandReview:Bool {commands.contains{$0.status != .success}}
    var label:String {
        switch outcome {
        case "completed":return "回答完了"
        case "unresolved":return "結果不明・記録終了"
        case "cancelled":return "中断要求済み・結果未確認"
        default:return "結果未確認"
        }
    }
}

extension Connection {
    func createLedger() throws {
        try run("""
        CREATE TABLE IF NOT EXISTS agent_runs(
          id TEXT PRIMARY KEY, question TEXT UNIQUE NOT NULL REFERENCES takt_messages,
          reply TEXT UNIQUE REFERENCES takt_messages, agent TEXT NOT NULL, rex_session TEXT NOT NULL,
          editing INTEGER NOT NULL, started TEXT DEFAULT CURRENT_TIMESTAMP, ended TEXT,
          outcome TEXT NOT NULL DEFAULT 'pending', draft TEXT NOT NULL DEFAULT '')
        """)
        try run("""
        CREATE TABLE IF NOT EXISTS pi_model_choices(
          run_id TEXT PRIMARY KEY REFERENCES agent_runs ON DELETE CASCADE,
          host TEXT NOT NULL,cwd TEXT NOT NULL,provider TEXT NOT NULL,model TEXT NOT NULL)
        """)
        try run("""
        CREATE TABLE IF NOT EXISTS usage_records(
          run_id TEXT PRIMARY KEY REFERENCES agent_runs ON DELETE CASCADE,
          source TEXT NOT NULL,total INTEGER NOT NULL CHECK(total >= 0))
        """)
        try run("""
        CREATE TABLE IF NOT EXISTS command_history(
          run_id TEXT NOT NULL REFERENCES agent_runs ON DELETE CASCADE,
          position INTEGER NOT NULL, status TEXT NOT NULL, exit_code INTEGER, duration_ms INTEGER,
          PRIMARY KEY(run_id,position))
        """)
        try run("""
        CREATE TABLE IF NOT EXISTS run_instructions(
          id TEXT PRIMARY KEY,run_id TEXT NOT NULL REFERENCES agent_runs ON DELETE CASCADE,
          body TEXT NOT NULL,state TEXT NOT NULL,created TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP)
        """)
        try run("""
        CREATE TABLE IF NOT EXISTS codex_threads(
          run_id TEXT PRIMARY KEY REFERENCES agent_runs, host TEXT NOT NULL,
          cwd TEXT NOT NULL, thread_id TEXT NOT NULL, turn_id TEXT NOT NULL)
        """)
        try run("""
        CREATE TABLE IF NOT EXISTS pi_sessions(
          run_id TEXT PRIMARY KEY REFERENCES agent_runs, host TEXT NOT NULL,
          cwd TEXT NOT NULL, thread_id TEXT NOT NULL, turn_id TEXT NOT NULL)
        """)
        try run("""
        CREATE TABLE IF NOT EXISTS edit_locations(
          run_id TEXT PRIMARY KEY REFERENCES agent_runs ON DELETE CASCADE,
          host TEXT NOT NULL,cwd TEXT NOT NULL)
        """)
        try run("""
        CREATE TABLE IF NOT EXISTS approvals(
          id TEXT PRIMARY KEY, run_id TEXT NOT NULL REFERENCES agent_runs,
          thread_id TEXT NOT NULL,turn_id TEXT NOT NULL,item_id TEXT NOT NULL,
          targets TEXT NOT NULL, requested TEXT DEFAULT CURRENT_TIMESTAMP,
          decision TEXT, decided TEXT, UNIQUE(run_id,thread_id,turn_id,item_id))
        """)
    }

    func recordCommands(_ commands:[ExecutionLog.Receipt],runID:String)throws {
        for (position,command) in commands.suffix(20).enumerated() {
            try run("""
                INSERT INTO command_history(run_id,position,status,exit_code,duration_ms)
                VALUES(?,?,?,NULLIF(?,''),NULLIF(?,''))
                """,[runID,String(position),command.status.rawValue,command.exit.map(String.init) ?? "",command.duration.map(String.init) ?? ""])
        }
    }

    func records(_ branch:ThreadNode) throws -> [String:RunRecord] {
        let rows = try run("""
        WITH RECURSIVE chain(id,parent) AS (
          SELECT id,parent FROM takt_messages WHERE id=?
          UNION ALL SELECT m.id,m.parent FROM takt_messages m JOIN chain c ON m.id=c.parent
        ) SELECT r.question,r.id,r.agent,r.started,r.outcome,r.draft,r.editing,
                 a.id,a.targets,a.decision,a.requested,r.rex_session,t.host,t.cwd,t.thread_id,t.turn_id,COALESCE(r.reply,r.question),
                 p.provider,p.model,u.source,u.total,COALESCE(e.host,t.host),COALESCE(e.cwd,t.cwd)
          FROM chain c JOIN agent_runs r ON r.question=c.id
          LEFT JOIN edit_locations e ON e.run_id=r.id
          LEFT JOIN usage_records u ON u.run_id=r.id
          LEFT JOIN pi_model_choices p ON p.run_id=r.id
          LEFT JOIN (
            SELECT *, 'Codex' AS kind FROM codex_threads UNION ALL SELECT *, 'Pi' AS kind FROM pi_sessions
          ) t ON t.run_id=r.id AND t.kind=r.agent
          LEFT JOIN approvals a ON a.run_id=r.id ORDER BY a.rowid
        """,[branch.head])
        var result:[String:RunRecord] = [:]
        for row in rows {
            if result[row[0]] == nil {
                result[row[0]] = RunRecord(id:row[1],agent:row[2],started:row[3],outcome:row[4],draft:row[5],editing:row[6]=="1",requestedModel:PiModel(["provider":row[17],"id":row[18]]))
            }
            if let source = ExecutionLog.Usage.Source(rawValue:row[19]),let total = Int(row[20]),total >= 0 {
                result[row[0]]?.usage = .init(source:source,total:total)
            }
            if row[4] != "completed" {
                result[row[0]]?.recoveryHead = row[16]
                result[row[0]]?.rexSession = row[11]
                if !row[15].isEmpty {result[row[0]]?.recovery = HarnessLink(host:row[12],cwd:row[13],thread:row[14],turn:row[15])}
            }
            if !row[7].isEmpty {
                let decision = EditDecision(rawValue:row[9])
                if decision == .recheckFailed {result[row[0]]?.recordConflict(row[8],host:row[21],root:row[22],session:row[11])}
                let state = decision?.label ?? "判断未確認"
                result[row[0]]?.decisions.append(row[10]+" UTC · "+state+"\n"+row[8])
            }
        }
        if !result.isEmpty {
            for row in try run("""
                WITH RECURSIVE chain(id,parent) AS (
                  SELECT id,parent FROM takt_messages WHERE id=?
                  UNION ALL SELECT m.id,m.parent FROM takt_messages m JOIN chain c ON m.id=c.parent
                ) SELECT r.question,h.status,h.exit_code,h.duration_ms FROM chain c
                  JOIN agent_runs r ON r.question=c.id JOIN command_history h ON h.run_id=r.id
                  JOIN takt_messages q ON q.id=r.question
                  WHERE q.origin=? OR r.reply IN (SELECT id FROM chain)
                  ORDER BY r.id,h.position
                """,[branch.head,branch.id]) {
                result[row[0]]?.commands.append(.init(status:ExecutionLog.Status(rawValue:row[1]) ?? .unknown,
                                                      exit:Int(row[2]),duration:Int(row[3])))
            }
            for row in try run("""
                WITH RECURSIVE chain(id,parent) AS (
                  SELECT id,parent FROM takt_messages WHERE id=?
                  UNION ALL SELECT m.id,m.parent FROM takt_messages m JOIN chain c ON m.id=c.parent
                ) SELECT r.question,i.body,i.state FROM chain c JOIN agent_runs r ON r.question=c.id
                  JOIN run_instructions i ON i.run_id=r.id
                  JOIN takt_messages q ON q.id=r.question
                  WHERE q.origin=? OR r.reply IN (SELECT id FROM chain)
                  ORDER BY i.rowid
                """,[branch.head,branch.id]) {
                let state = Instruction.State(rawValue:row[2]) ?? .unknown
                result[row[0]]?.instructions.append(state.receipt+" · "+row[1])
            }
        }
        return result
    }
}

// Each write is committed before the corresponding approval is passed back to the CLI.
struct RunLedger:Sendable {
    let url:URL
    let id:String

    private let channel = InstructionChannel()
    var instruction:Instruction? {channel.item.withLock{$0}}

    func enqueue(_ text:String,agent:Harness) throws {
        let item = Instruction(body:text)
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,text.utf8.count <= 16000,
              !text.contains("\0"),agent != .pi || !text.trimmingCharacters(in:.whitespacesAndNewlines).hasPrefix("/")
        else {throw Failure("追加指示は16 KB以内の文章にしてください。Pi のスラッシュコマンドは使えません。")}
        try channel.item.withLock { current in
            guard current == nil else {throw Failure("前の追加指示の状態を確認してください。")}
            try write("""
              INSERT INTO run_instructions(id,run_id,body,state)
              SELECT ?,id,?,'waiting' FROM agent_runs WHERE id=? AND agent=? AND outcome='pending'
              """,[item.id,text,id,agent.rawValue])
            current = item
        }
    }
    func transition(_ item:Instruction,to state:Instruction.State) throws {
        try channel.item.withLock { current in
            guard current == item,item.state.canMove(to:state) else {throw Failure("追加指示の状態が変わりました。")}
            try write("""
              UPDATE run_instructions SET state=? WHERE id=? AND run_id=? AND state=?
                AND EXISTS(SELECT 1 FROM agent_runs WHERE id=? AND outcome='pending')
              """,[state.rawValue,item.id,id,item.state.rawValue,id])
            current?.state = state
        }
    }
    func release(_ item:Instruction) {
        channel.item.withLock {current in
            if current == item && item.state.finished {current = nil}
        }
    }

    private func write(_ sql:String,_ values:[String]) throws {
        let db = try Connection(url)
        try db.run("PRAGMA foreign_keys=ON")
        try db.run(sql,values)
        guard try db.run("SELECT changes()").first?.first == "1" else {
            throw Failure("実行状態が変わったため記録できません。")
        }
    }
    func bind(_ link:HarnessLink,agent:Harness = .codex) throws {
        try write("""
            INSERT INTO \(agent.linkTable)(run_id,host,cwd,thread_id,turn_id)
            SELECT id,?,?,?,? FROM agent_runs WHERE id=? AND outcome='pending' AND agent=?
            """,[link.host,link.cwd,link.thread,link.turn,id,agent.rawValue])
    }
    func completePi(marker:String,leaf:String) throws {
        try write("""
            UPDATE pi_sessions SET turn_id=? WHERE run_id=? AND turn_id=?
              AND EXISTS(SELECT 1 FROM agent_runs WHERE id=? AND outcome='pending' AND agent='Pi')
            """,[leaf,id,marker,id])
    }
    func checkpointCommands(_ commands:[ExecutionLog.Receipt],usage:ExecutionLog.Usage? = nil) throws {
        guard !commands.isEmpty || usage != nil else {return}
        let db = try Connection(url)
        try db.run("PRAGMA foreign_keys=ON")
        try db.run("BEGIN IMMEDIATE")
        do {
            guard try !db.run("SELECT 1 FROM agent_runs WHERE id=? AND outcome='pending'",[id]).isEmpty
            else {throw Failure("終了した実行のコマンド履歴は更新できません。")}
            if let usage {
                try db.run("INSERT OR REPLACE INTO usage_records(run_id,source,total) VALUES(?,?,?)",
                           [id,usage.source.rawValue,String(usage.total)])
            }
            if !commands.isEmpty {
                try db.run("DELETE FROM command_history WHERE run_id=?",[id])
                try db.recordCommands(commands,runID:id)
            }
            try db.run("COMMIT")
        } catch {
            _ = try? db.run("ROLLBACK")
            throw error
        }
    }
    func checkpoint(_ text:String) throws {
        try write("UPDATE agent_runs SET draft=? WHERE id=? AND outcome='pending'",[text,id])
    }
    func request(_ change:EditReview,resuming:Bool = false) throws {
        let replay = resuming ? """
            ON CONFLICT(run_id,thread_id,turn_id,item_id) DO UPDATE SET id=excluded.id
            WHERE approvals.decision IS NULL AND approvals.targets=excluded.targets
            """ : ""
        let targets = change.files.map{$0.operation+" · "+$0.id}.joined(separator:"\n")
        try write("""
            INSERT INTO approvals(id,run_id,thread_id,turn_id,item_id,targets)
            SELECT ?,id,?,?,?,? FROM agent_runs WHERE id=? AND outcome='pending' AND editing=1
            \(replay)
            """,[change.id.uuidString,change.thread,change.turn,change.item,targets,id])
    }
    func decide(_ change:EditReview,decision:EditDecision) throws {
        try write("""
            UPDATE approvals SET decision=?,decided=CURRENT_TIMESTAMP
            WHERE id=? AND run_id=? AND decision IS NULL
              AND EXISTS(SELECT 1 FROM agent_runs WHERE id=? AND outcome='pending')
            """,[decision.rawValue,change.id.uuidString,id,id])
    }
}

extension Harness {
    var linkTable:String { self == .pi ? "pi_sessions":"codex_threads" }
}

struct PiChoice:Sendable {
    let host,cwd:String
    let model:PiModel

    static func latest(_ url:URL,branch:ThreadNode,host:String,cwd:String,session:String)throws -> PiModel? {
        let db = try Connection(url)
        guard let row = try db.run("""
            SELECT p.provider,p.model,p.host,p.cwd,r.rex_session FROM agent_runs r
            JOIN takt_messages m ON m.id=r.question
            LEFT JOIN pi_model_choices p ON p.run_id=r.id
            WHERE m.origin=? AND r.agent='Pi' AND r.outcome='completed'
            ORDER BY r.rowid DESC LIMIT 1
            """,[branch.id]).first,row[2] == host,row[3].utf8.elementsEqual(cwd.utf8),row[4] == session else {return nil}
        return PiModel(["provider":row[0],"id":row[1]])
    }
}

struct HarnessLink:Sendable,Equatable {
    let host,cwd,thread,turn:String

    static func latest(_ url:URL,branch:ThreadNode,host:String,cwd:String,session:String,agent:Harness = .codex) throws -> Self? {
        let rows = try Connection(url).run("""
            SELECT r.outcome,r.rex_session,t.host,t.cwd,t.thread_id,t.turn_id
            FROM agent_runs r JOIN takt_messages m ON m.id=r.question
            LEFT JOIN \(agent.linkTable) t ON t.run_id=r.id AND r.agent=?
            WHERE m.origin=? ORDER BY r.rowid DESC LIMIT 1
            """,[agent.rawValue,branch.id])
        guard let row = rows.first,row[0]=="completed",row[1]==session,row[2]==host,row[3].utf8.elementsEqual(cwd.utf8),
              !row[4].isEmpty,!row[5].isEmpty else {return nil}
        return Self(host:host,cwd:cwd,thread:row[4],turn:row[5])
    }
}

private final class InstructionChannel:Sendable {
    let item = Mutex<Instruction?>(nil)
}

struct Instruction:Identifiable,Equatable,Sendable {
    enum State:String,Sendable {
        case waiting, dispatching, accepted, rejected, cancelled, unknown
        var finished:Bool {self != .waiting && self != .dispatching}
        func canMove(to next:Self) -> Bool {
            switch self {
            case .waiting:return next == .dispatching || next == .cancelled
            case .dispatching:return [.accepted,.rejected,.unknown].contains(next)
            default:return false
            }
        }
        var receipt:String {
            switch self {
            case .waiting:return "未送信"
            case .dispatching,.unknown:return "受付未確認"
            case .accepted:return "受付済み"
            case .cancelled:return "取消済み"
            case .rejected:return "受付拒否"
            }
        }
    }
    let id = UUID().uuidString
    let body:String
    var state:State = .waiting
}
