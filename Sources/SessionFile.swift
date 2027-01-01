import Foundation

struct SessionFile:Sendable {
    struct Record:Codable,Sendable {
        let type,id:String
        let data:[String:String]
    }
    static let limit = 32 * 1024 * 1024
    static var invalid:Failure {Failure("会話ファイルの形式、版、容量または参照が不正です。")}
    private let records:[Record]
    var title:String {records[0].data["title"]!}
    var count:Int {records.filter{$0.type=="message"}.count}
    var branches:Int {records.filter{$0.type=="branch"}.count}

    static func export(_ session:LocalSession,from url:URL) throws -> Data {
        let db = try Connection(url)
        try db.run("BEGIN")
        defer {_ = try? db.run("ROLLBACK")}
        guard let active = try db.run("""
          SELECT a.branch FROM takt_active a JOIN local_sessions s ON s.scope=a.scope
          JOIN local_spaces w ON w.id=s.space WHERE s.id=? AND s.scope=? AND s.deleted IS NULL AND w.deleted IS NULL
          """,[session.id,session.scope]).first?.first else {throw invalid}
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys,.withoutEscapingSlashes]
        var output = Data()
        func append(_ type:String,_ id:String,_ data:[String:String]) throws {
            output.append(try encoder.encode(Record(type:type,id:id,data:data)))
            output.append(10)
            guard output.count <= limit else {throw invalid}
        }
        try BranchPurpose.prepare(db)
        let purposes = try db.run("SELECT p.branch,p.purpose FROM branch_purposes p JOIN takt_branches b ON b.id=p.branch WHERE b.scope=?",[session.scope])
        let byID = Dictionary(uniqueKeysWithValues:purposes.map{($0[0],$0[1])})
        let version = try db.run("""
            SELECT 1 FROM takt_messages m JOIN takt_branches b ON b.id=m.origin
            WHERE b.scope=? AND m.role='instruction' LIMIT 1
            """,[session.scope]).isEmpty ? "1":"2"
        try append("session",session.id,["version":byID.isEmpty ? version:"3","scope":"session","active":active,"title":session.title])
        for r in try db.run("SELECT id,title,parent,head,fork FROM takt_branches WHERE scope=? ORDER BY rowid",[session.scope]) {
            var fields = ["title":r[1],"parent":r[2],"head":r[3],"fork":r[4]]
            fields["purpose"] = byID[r[0]]
            try append("branch",r[0],fields)
        }
        for r in try db.run("""
          SELECT m.id,m.origin,m.parent,m.role,m.body,m.created FROM takt_messages m
          JOIN takt_branches b ON b.id=m.origin WHERE b.scope=? ORDER BY m.rowid
          """,[session.scope]) {
            try append("message",r[0],["origin":r[1],"parent":r[2],"role":r[3],"body":r[4],"created":r[5]])
        }
        for r in try db.run("""
          SELECT x.source,x.destination,x.source_head,x.destination_head,x.message FROM takt_merges x
          JOIN takt_branches b ON b.id=x.destination WHERE b.scope=? ORDER BY x.rowid
          """,[session.scope]) {
            try append("merge",UUID().uuidString,["source":r[0],"destination":r[1],"sourceHead":r[2],"destinationHead":r[3],"message":r[4]])
        }
        _ = try SessionFile(output)
        return output
    }

    init(_ bytes:Data) throws {
        guard !bytes.isEmpty,bytes.count <= Self.limit else {throw Self.invalid}
        let decoder = JSONDecoder()
        var rows = [Record](), ids = Set<String>()
        var parents = [String:String](), forks = [String:String](), heads = [String:String]()
        var last = [String:String](), origin = [String:String](), previous = [String:String]()
        var merged = Set<String>(), mergePoints = Set<String>(), depth = [String:Int]()
        var positions = [String:Int]()
        func belongs(_ message:String,to branch:String) -> Bool {
            var cursor = branch, bound = Int.max
            guard let index = positions[message] else {return false}
            while !cursor.isEmpty {
                if origin[message] == cursor {return index <= bound}
                guard let fork = forks[cursor],let point = positions[fork],let parent = parents[cursor] else {return false}
                bound = min(bound,point)
                cursor = parent
            }
            return false
        }
        for line in bytes.split(separator:10,maxSplits:100_001) {
            guard rows.count < 100_000,let row = try? decoder.decode(Record.self,from:line),
                  UUID(uuidString:row.id) != nil,ids.insert(row.id).inserted else {throw Self.invalid}
            let d = row.data,id = row.id
            func field(_ name:String)->String {d[name] ?? ""}
            let parent = field("parent")
            switch row.type {
            case "session":
                guard rows.isEmpty,["1","2","3"].contains(field("version")),field("scope")=="session",d.count==4,
                      (1...100).contains(field("title").count) else {throw Self.invalid}
            case "branch":
                if let purpose = d["purpose"] {
                    guard rows.first?.data["version"] == "3",!parent.isEmpty,BranchPurpose(rawValue:purpose) != nil else {throw Self.invalid}
                }
                guard !rows.isEmpty,Set(d.keys).subtracting(["purpose"])==["parent","title","head","fork"],field("title").count <= 500,
                      (parents.isEmpty ? parent.isEmpty && field("fork").isEmpty : parents[parent] != nil && !field("fork").isEmpty),
                      (depth[parent] ?? 0)<128 else {throw Self.invalid}
                parents[id]=parent
                depth[id]=(depth[parent] ?? 0)+1
                heads[id]=field("head")
                forks[id]=field("fork")
                last[id]=field("fork")
            case "message":
                let branch = field("origin")
                guard Set(d.keys)==["origin","parent","role","body","created"],last[branch]==parent,
                      parent.isEmpty || origin[parent] != nil,
                      ["user","instruction","memo","Codex","Pi","merge","status"].contains(field("role")),
                      field("created").count <= 40 else {throw Self.invalid}
                if field("role")=="instruction" {
                    guard rows.first?.data["version"] != "1",!parent.isEmpty,origin[parent] == branch,
                          field("body").utf8.count <= 16000 else {throw Self.invalid}
                }
                if field("role")=="merge" {merged.insert(id)}
                origin[id]=branch
                previous[id]=parent
                positions[id]=rows.count
                last[branch]=id
            case "merge":
                let src=field("source"),dst=field("destination"),head=field("sourceHead"),msg=field("message")
                guard Set(d.keys)==["source","destination","sourceHead","destinationHead","message"],
                      parents[src]==dst,origin[head]==src,origin[msg]==dst,previous[msg]==field("destinationHead"),
                      (positions[head] ?? Int.max)<(positions[msg] ?? 0),merged.remove(msg) != nil,
                      mergePoints.insert(head).inserted else {throw Self.invalid}
            default:throw Self.invalid
            }
            rows.append(row)
        }
        guard let header=rows.first,header.type=="session",parents[header.data["active"] ?? ""] != nil,
              heads==last,merged.isEmpty else {throw Self.invalid}
        for (branch,parent) in parents where !parent.isEmpty {
            guard belongs(forks[branch]!,to:parent) else {throw Self.invalid}
        }
        records=rows
    }

    func insert(into db:Connection,scope:String) throws {
        try BranchPurpose.prepare(db)
        var map = ["":""]
        for row in records {map[row.id]=UUID().uuidString}
        for row in records {
            let d=row.data,id=map[row.id]!
            func ref(_ key:String)->String {map[d[key]!]!}
            switch row.type {
            case "branch":
                try db.run("INSERT INTO takt_branches(id,scope,title,parent) VALUES(?,?,?,NULLIF(?,''))",[id,scope,d["title"]!,ref("parent")])
                if let purpose = d["purpose"] {try db.run("INSERT INTO branch_purposes VALUES(?,?)",[id,purpose])}
            case "message":
                try db.run("INSERT INTO takt_messages(id,origin,parent,role,body,created) VALUES(?,?,NULLIF(?,''),?,?,?)",[id,ref("origin"),ref("parent"),d["role"]!,d["body"]!,d["created"]!])
            case "merge":
                try db.run("INSERT INTO takt_merges VALUES(?,?,?,?,?)",[ref("source"),ref("destination"),ref("sourceHead"),ref("destinationHead"),ref("message")])
            default:break
            }
        }
        for row in records where row.type=="branch" {
            try db.run("UPDATE takt_branches SET head=NULLIF(?,''),fork=NULLIF(?, '') WHERE id=?",[map[row.data["head"]!]!,map[row.data["fork"]!]!,map[row.id]!])
        }
        try db.run("INSERT INTO takt_active VALUES(?,?)",[scope,map[records[0].data["active"]!]!])
    }
}
