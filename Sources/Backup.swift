import Foundation
import SQLite3
import CryptoKit

struct BackupPreferences:Codable,Sendable {
    let color,zoom:Int
    let gloss,code:Double
    let follow,files,terminal:Bool
    struct Recording:Codable,Sendable,Equatable {
        let key:Int
        let toggle:Bool
        var valid:Bool {key == 0 || HoldKey.keys[key] != nil}
        var label:String {
            key == 0 ? "録音キーはオフ" : "F"+String(key)+" · "+(toggle ? "押すたびに切替":"長押し")
        }
    }
    let recording:Recording?
    let model:String
    var valid:Bool {
        (0...4).contains(color) && (-2...5).contains(zoom) && (0...1).contains(gloss) &&
        (11...22).contains(code) && model.utf8.count <= 1024 && recording?.valid != false
    }
    init(_ defaults:UserDefaults) {
        let binding = Recording(key:defaults.integer(forKey:HoldKey.preference),
                                toggle:defaults.bool(forKey:HoldKey.togglePreference))
        recording = binding.valid ? binding:nil
        color = defaults.integer(forKey:"takt.color")
        zoom = defaults.integer(forKey:"takt.zoomSteps")
        gloss = defaults.object(forKey:"takt.gloss") as? Double ?? 0.45
        code = defaults.object(forKey:"takt.codeSize") as? Double ?? 13
        follow = defaults.object(forKey:"takt.followText") as? Bool ?? true
        files = defaults.object(forKey:"showFileTree") as? Bool ?? true
        terminal = defaults.object(forKey:"terminal.expanded") as? Bool ?? true
        model = defaults.string(forKey:"jev.model") ?? "jev-latest"
    }
    func apply(_ defaults:UserDefaults,restoreRecording:Bool = false) {
        if restoreRecording,let recording,recording.valid {
            defaults.set(recording.key,forKey:HoldKey.preference)
            defaults.set(recording.toggle,forKey:HoldKey.togglePreference)
        }
        defaults.set(color,forKey:"takt.color")
        defaults.set(zoom,forKey:"takt.zoomSteps")
        defaults.set(gloss,forKey:"takt.gloss")
        defaults.set(code,forKey:"takt.codeSize")
        defaults.set(follow,forKey:"takt.followText")
        defaults.set(files,forKey:"showFileTree")
        defaults.set(terminal,forKey:"terminal.expanded")
        defaults.set(model,forKey:"jev.model")
        defaults.set(false,forKey:"jev.enabled")
        defaults.set(false,forKey:"jev.evaluate")
    }
}

struct Archive:Codable,Sendable {
    let version:Int
    let created:Date
    let database:Data
    let digest:Data
    let settings:BackupPreferences
}

extension Connection {
    func copyPages(to target:Connection) throws {
        guard let operation = sqlite3_backup_init(target.db,"main",db,"main") else {throw Failure("退避先を開けません。")}
        let status = sqlite3_backup_step(operation,-1)
        let closed = sqlite3_backup_finish(operation)
        guard status == SQLITE_DONE,closed == SQLITE_OK else {throw Failure("DB のコピーに失敗しました。")}
    }
}

struct Backups:Sendable {
    let url:URL
    var directory:URL {url.deletingLastPathComponent().appendingPathComponent("Backups",isDirectory:true)}
    private let invalid = Failure("形式、版、または整合性の検査に失敗しました。")
    private let maxBytes = 512*1024*1024

    private func temporary<T>(_ body:(URL)throws->T)throws -> T {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer {try? fm.removeItem(at:dir)}
        return try body(dir)
    }

    private func check(_ db:Connection,dir:URL)throws {
        try db.run("PRAGMA trusted_schema=OFF")
        guard try db.run("PRAGMA user_version") == [["0"]],
              try db.run("PRAGMA integrity_check") == [["ok"]],
              try db.run("PRAGMA foreign_key_check").isEmpty else {throw invalid}
        let template = Notebook(url:dir.appendingPathComponent("schema.db"))
        _ = try template.library(.load("/example"))
        _ = try template.history("/example")
        let sql = "SELECT name,sql FROM sqlite_schema WHERE name NOT LIKE 'sqlite_%'"
        let known = try Connection(template.url).run(sql)
        let actual = try db.run(sql)
        guard !actual.isEmpty,actual.allSatisfy({known.contains($0)}) else {throw invalid}
        let tables = Set(actual.map{$0[0]})
        if tables.contains("takt_messages") {
            for table in ["takt_messages","takt_branches"] {
                let rows = try db.run("SELECT id,parent FROM "+table)
                var parents:[String:String] = [:]
                for row in rows {
                    guard !row[0].isEmpty,parents[row[0]] == nil else {throw invalid}
                    parents[row[0]] = row[1]
                }
                var seen = Set<String>()
                for row in rows {
                    var id = row[0],chain = Set<String>()
                    while !id.isEmpty && !seen.contains(id) {
                        guard chain.insert(id).inserted,let parent = parents[id] else {throw invalid}
                        id = parent
                    }
                    seen.formUnion(chain)
                }
            }
            guard try db.run("""
                SELECT 1 FROM takt_branches b JOIN takt_branches p ON p.id=b.parent WHERE p.scope<>b.scope
                UNION ALL SELECT 1 FROM takt_branches b JOIN takt_messages m ON m.id=b.head OR m.id=b.fork
                  JOIN takt_branches origin ON origin.id=m.origin WHERE origin.scope<>b.scope
                UNION ALL SELECT 1 FROM takt_active a JOIN takt_branches b ON b.id=a.branch WHERE a.scope<>b.scope
                UNION ALL SELECT 1 FROM takt_messages m JOIN takt_messages p ON p.id=m.parent
                JOIN takt_branches a ON a.id=m.origin JOIN takt_branches b ON b.id=p.origin
                WHERE a.scope<>b.scope LIMIT 1
                """).isEmpty else {throw invalid}
        }
        if tables.contains("local_spaces") {
            guard try db.run("SELECT 1 FROM local_spaces WHERE substr(path,1,1)<>'/' AND substr(path,1,4)<>'rex:' LIMIT 1").isEmpty else {throw invalid}
        }
    }

    func capture(_ settings:BackupPreferences,now:Date = Date())throws -> Archive {
        guard FileManager.default.fileExists(atPath:url.path) else {throw Failure("保存済みのデータがありません。")}
        return try temporary {dir in
            let target = dir.appendingPathComponent("copy.sqlite")
            let copy = try Connection(target)
            try Connection(url).copyPages(to:copy)
            try copy.run("PRAGMA journal_mode=DELETE")
            try check(copy,dir:dir)
            guard (try target.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max)<maxBytes else {throw invalid}
            let data = try Data(contentsOf:target)
            return Archive(version:1,created:now,database:data,digest:Data(SHA256.hash(data:data)),settings:settings)
        }
    }
    func save(_ archive:Archive,to destination:URL)throws {
        guard destination.pathExtension == "taktbackup",destination.standardizedFileURL != url.standardizedFileURL else {throw invalid}
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(archive)
        guard data.count <= maxBytes else {throw invalid}
        let scratch = destination.deletingLastPathComponent().appendingPathComponent("."+UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at:scratch,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer {try? fm.removeItem(at:scratch)}
        let file = scratch.appendingPathComponent("data")
        try data.write(to:file)
        try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
        try fm.moveItem(at:file,to:destination)
    }
    func read(_ file:URL)throws -> Archive {
        let info = try file.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true,(info.fileSize ?? Int.max)<=maxBytes else {throw invalid}
        let archive = try PropertyListDecoder().decode(Archive.self,from:Data(contentsOf:file))
        guard archive.version == 1,archive.settings.valid,archive.digest == Data(SHA256.hash(data:archive.database)) else {throw invalid}
        return archive
    }
    private func prepare()throws {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
    }
    func restore(_ archive:Archive,current:BackupPreferences)throws {
        guard archive.version == 1,archive.settings.valid,archive.digest == Data(SHA256.hash(data:archive.database)) else {throw invalid}
        try temporary {dir in
            let staged = dir.appendingPathComponent("staged.sqlite")
            try archive.database.write(to:staged)
            let db = try Connection(staged)
            try check(db,dir:dir)
            try prepare()
            if FileManager.default.fileExists(atPath:url.path) {
                let safety = directory.appendingPathComponent("before-"+UUID().uuidString+".taktbackup")
                try save(capture(current),to:safety)
            }
            try db.copyPages(to:Connection(url))
        }
    }
    func daily(_ settings:BackupPreferences,now:Date = Date())throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath:url.path) else {return}
        try prepare()
        let day = Int(now.timeIntervalSince1970/86400)
        let file = directory.appendingPathComponent("daily-\(day).taktbackup")
        if !fm.fileExists(atPath:file.path) {try save(capture(settings,now:now),to:file)}
        let files = try fm.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil)
            .filter{$0.lastPathComponent.range(of:"^daily-[0-9]+\\.taktbackup$",options:.regularExpression) != nil}
            .sorted{$0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedDescending}
        for old in files.dropFirst(7) {
            let meta = try old.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
            if meta.isRegularFile == true && meta.isSymbolicLink != true {try fm.removeItem(at:old)}
        }
    }
}
