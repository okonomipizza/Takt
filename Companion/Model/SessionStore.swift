import SwiftUI

extension Model {
  func refreshSessions() throws {
    guard let db else { return }
    let prefix = worktree.uuidString
    try db.run(
      "CREATE TABLE IF NOT EXISTS reader_sessions(scope TEXT PRIMARY KEY,title TEXT NOT NULL)")
    let rows = try db.run(
      """
      SELECT substr(v.scope,37),coalesce(s.title,''),v.path,v.tab
      FROM views v LEFT JOIN reader_sessions s ON s.scope=v.scope
      WHERE substr(v.scope,1,36)=? AND v.scope<>? ORDER BY v.rowid DESC
      """, [prefix, prefix + "local-browser"])
    sessions = rows.map { row in
      let file = (row[2] as NSString).lastPathComponent
      let fallback = file.isEmpty ? (row[0].hasPrefix("takt:pi:") ? "Pi" : row[0].hasPrefix("takt:mcp:") ? "MCP" : "Codex") : (row[3] == "2" ? "Diff · " : "") + file
      return Session(id: row[0], title: row[1].isEmpty ? fallback : row[1])
    }
  }
  func selectSession(_ id: String) {
    guard id != thread, sessions.contains(where: { $0.id == id }) else { return }
    do {
      try activate(id)
      try restoreSession()
      status = "接続済み"
    } catch { status = error.localizedDescription }
  }
  func key(_ name: String) throws -> UUID {
    try db?.run("INSERT OR IGNORE INTO ids VALUES(?,?)", [name, UUID().uuidString])
    guard let row = try db?.run("SELECT id FROM ids WHERE name=?", [name]).first,
      let id = UUID(uuidString: row[0])
    else { throw Failure("DB error") }
    return id
  }
  var scope: String { worktree.uuidString + thread }
  var range: [Int]? {
    guard case .selection(let r) = reading.selection?.indices, !r.isEmpty else { return nil }
    let idx = LineIndex(reading.text)
    let ns = NSRange(r, in: reading.text)
    return [idx.line(at: ns.location) + 1, idx.line(at: NSMaxRange(ns) - 1) + 1]
  }
  @discardableResult
  func save() -> Bool {
    guard !thread.isEmpty else { return true }
    do {
      guard let db else { throw Failure("DB unavailable") }
      try db.transaction { try persist(db) }
      saveWarning = nil
      return true
    } catch {
      saveWarning = "閲覧位置を保存できません"
      return false
    }
  }
  func saveBeforeLeaving() throws {
    guard save() else { throw Failure("閲覧位置を保存できません") }
  }

  private func persist(_ db: Connection) throws {
    try db.run(
      "INSERT OR REPLACE INTO views VALUES(?,?,?,?)",
      [scope, reading.path, String(reading.tab.rawValue), String(range?.first ?? 1)])
    if let current {
      guard let store else { throw Failure("図解を保存できません") }
      try store.save(camera, for: current)
    }
    if thread != "local-browser" {
      if let title = page?.diagram.title, reading.tab == .diagram {
        try db.run("INSERT OR REPLACE INTO reader_sessions VALUES(?,?)", [scope, title])
      }
      try refreshSessions()
    }
  }
  func load(_ id: UUID?) throws {
    guard let store else { return }
    if let id { try store.select(id) }
    try adopt(store, thread: thread)
  }
  func clearSession() {
    reading = ReadingState()
    thread = ""
    store = nil
    entries = []
    current = nil
    page = nil
    camera = .init()
    cancelSnippet()
  }

  func diagramStore(for id: String) throws -> CompanionDiagrams {
    guard let db else { throw Failure("DB unavailable") }
    return try CompanionDiagrams(db: db, scope: .init(host: host, worktree: worktree, thread: id))
  }

  func activate(_ id: String) throws {
    try saveBeforeLeaving()
    try adopt(diagramStore(for: id), thread: id)
  }

  func adopt(_ target: CompanionDiagrams, thread id: String) throws {
    let history = try target.entries()
    let cursor = try target.current()
    let snapshot = try cursor.map { try target.snapshot($0) }
    if thread != id { clearSession() }
    if current != cursor { cancelSnippet() }
    thread = id
    store = target
    entries = history
    current = cursor
    page = snapshot
    camera = snapshot?.camera ?? .init()
  }
  func restoreSession() throws {
    if let r = try db?.run("SELECT path,tab,line FROM views WHERE scope=?", [scope]).first {
      reading.tab = ReaderTab(rawValue: Int(r[1]) ?? 1) ?? .code
      reading.path = r[0]
      if reading.tab != .diagram && !r[0].isEmpty {
        request(reading.tab == .diff ? "show_diff" : "show_code", ["path": r[0], "line": Int(r[2]) ?? 1])
      }
    } else {
      if page != nil { reading.tab = .diagram }
      save()
    }

  }
}
