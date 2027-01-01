import Foundation
import SQLite3

final class Connection {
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
    func transaction<T>(_ body: () throws -> T) throws -> T {
        try run("SAVEPOINT reader_write")
        do {
            let result = try body()
            try run("RELEASE reader_write")
            return result
        } catch {
            _ = try? run("ROLLBACK TO reader_write")
            _ = try? run("RELEASE reader_write")
            throw error
        }
    }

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
