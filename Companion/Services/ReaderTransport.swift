import SwiftUI

typealias Dict = [String: Any]
struct FileItem: Decodable {
  let name: String
  let file: Bool
}
struct Packet: Decodable, Sendable {
  struct Args: Decodable, Sendable {
    var path, diagram, parent, expected, snippetID: String?
    var lane, requestID, pendingID: String?
    var preview,ignore: Bool?
    var originVersion:String?
    var line, end: Int?
  }
  var thread, action, text, error, ready, version: String?
  var canDefer: Bool?
  var ack: String?
  var args: Args?
  var versions: [String: String]?
  var branch, head, patchVersion, gitError: String?
  var changes: [GitChange]?
  var features: [String]?
  var target:Hit?
  var hits: [Hit]?
  var partial: Bool?
  var files: [FileItem]?
}

extension Model {
  func send(_ data: Dict) {
    guard process.isRunning, let bytes = try? JSONSerialization.data(withJSONObject: data) else {
      return
    }
    do { try input.fileHandleForWriting.write(contentsOf: bytes + Data([10])) }
    catch { status = "Reader への送信に失敗しました" }
  }
  func cancelSnippet() {
    cancelRequest("snippet")
    snippetID = nil
    snippet = nil
  }

  func requestSnippet(_ args: Dict) {
    let id = UUID().uuidString
    snippetID = id
    request("show_code", args.merging(["snippetID": id]) { _, new in new })
  }

  func accept(_ p: Packet) throws {
    if let root = p.ready {
      if let remote, root != remote.root { throw Failure("SSH の表示先が一致しません") }
      features = Set(p.features ?? [])
      changes = []; gitError = nil; branch = nil
      workspace = root
      host = try key(
        remote.map { "ssh:" + $0.destination }
          ?? (process.executableURL?.lastPathComponent == "ssh"
            ? (process.arguments ?? []).dropLast(4).joined(separator: " ") : "local"))
      worktree = try key(host.uuidString + root)
      if local {
        projects =
          [root]
          + (defaults?.stringArray(forKey: "readerProjects") ?? projects).filter { $0 != root }
        defaults?.set(projects, forKey: "readerProjects")
      } else {
        if let remote {
          remotes = [remote] + remotes.filter { $0 != remote }
          defaults?.set(try JSONEncoder().encode(remotes), forKey: "readerSSHProjects")
        }
      }
      completeBinding(remote?.destination ?? "",root)
      try refreshSessions()
      if let row = try db?.run(
        "SELECT substr(scope,37) FROM views WHERE substr(scope,1,36)=? ORDER BY rowid DESC LIMIT 1",
        [worktree.uuidString]
      ).first {
        try activate(row[0])
        try restoreSession()
      } else {
        try activate("local-browser")
      }
      request("list", ["path": ""])
      revealPath()
      status = "接続済み"
      return
    }
    guard consume(p) else { return }
    if p.ack == nil && p.action == "search" {
      guard p.thread == thread, lookup?.remote == true else {return}
      hits = p.hits ?? []
      searchNote = p.error ?? (p.partial == true ? "一部のみ · 走査上限または読取対象外あり" : "\(hits.count) 件")
      return
    }
    if p.ack == nil && p.action == "observe" {
      if p.thread == thread { applyObservation(p) }
      return
    }
    var result: Dict = ["reply": p.ack ?? ""]
    defer { if p.ack != nil { send(result) } }
    do {
      if p.action == "list", p.ack == nil, p.error == nil {
        directories[p.args?.path ?? ""] = (p.files ?? []).sorted { a, b in
          a.file == b.file ? a.name.localizedStandardCompare(b.name) == .orderedAscending : !a.file
        }
        return
      }
      if p.ack == nil, !thread.isEmpty, p.thread != thread { return }
      if let id = p.args?.snippetID, id != snippetID { return }
      if let e = p.error { throw Failure(e) }
      guard var id = p.thread, !id.isEmpty, let action = p.action else {
        throw Failure("会話を特定できません")
      }
      if p.ack != nil && ["open_view","show_diagram","show_code","show_diff"].contains(action) && shouldHold() {
        result.merge(try hold(p,thread:id,action:action)) { _,new in new }
        return
      }
      var accepted: UUID?
      if p.ack == nil, let raw = p.args?.pendingID {
        guard let item = pending.first(where:{$0.id.uuidString == raw}) else { return }
        guard item.version == p.version, item.path == p.args?.path, item.action == action else {
          throw Failure("保留中にファイルが変更されました")
        }
        id = item.thread
        accepted = item.id
      }
      let switched = id != thread
      if switched {
        guard accepted != nil || p.ack != nil || (thread.isEmpty && id == "local-browser"),
          !["get_selection", "get_view_state", "resolve_symbol"].contains(action)
        else { throw Failure("対象の会話が開かれていません") }
      }
      let a = p.args
      switch action {
      case "open_view":
        guard switched else { break }
        try activate(id)
        try restoreSession()

      case "show_code", "show_diff":
        if let expected = a?.expected, expected != p.version { throw Failure("参照時からファイルが変わりました") }
        if a?.snippetID != nil {
          let rows = (p.text ?? "").components(separatedBy: "\n")
          let start = a?.line ?? 1
          let end = a?.end ?? start
          guard start > 0, end >= start, end <= rows.count else { throw Failure("行範囲が無効です") }
          snippet = Snippet(path: a?.path ?? "", start: start, end: end,
                            text: rows[(start - 1)...(end - 1)].joined(separator: "\n"))
          break
        }
        let body = p.text ?? ""
        let lo = a?.line ?? 1
        let hi = a?.end ?? lo
        var next: TextSelection?
        if action == "show_code" && body.isEmpty && (lo != 1 || hi != 1) {
          throw Failure("行範囲が無効です")
        }
        if action == "show_code" && !body.isEmpty {
          guard lo > 0, hi >= lo, let ns = LineIndex(body).selection(lo - 1, hi - 1),
            let r = Range(ns, in: body)
          else { throw Failure("行範囲が無効です") }
          next = TextSelection(range: r)
        }
        if switched { try activate(id) } else if saveWarning != nil { try saveBeforeLeaving() }
        if p.ack != nil { cancelRequest() }
        let path = a?.path ?? ""
        if action == "show_diff" {ignoreSpaces = a?.ignore == true}
        let nextState = ReadingState(path:path, text:body, version:p.version ?? "",
                                     tab:action == "show_code" ? .code : .diff,
                                     wide:action == "show_diff" && reading.wide,
                                     selection:next,diffHead:p.head,diffFocus:reading.path == path ? reading.diffFocus : 0)
        display(nextState, requestID:p.ack == nil ? a?.requestID : nil, record:!switched)
        revealPath()
        save()
      case "show_diagram":
        let target = try diagramStore(for: id)
        try saveBeforeLeaving()
        _ = try appendDiagram(p,to:target,select:true)
        let from = visit
        try adopt(target, thread: id)
        if !switched && from.tab != .diagram && !from.path.isEmpty { trail.push(from) }
        cancelRequest()
        reading.tab = .diagram
        reading.wide = false
        reading.share = false
        save()
      case "get_selection":
        guard reading.share, reading.tab == .code, let range else { throw Failure("コードを選択し、共有をオンにしてください") }
        result["lines"] = range
        result["checkVersion"] = true
      case "resolve_symbol":
        result["definition"] = p.text
        if p.ack == nil {
          guard let target = p.target, p.args?.path == reading.path,
                p.args?.originVersion == reading.version else {throw Failure("定義を確認できません")}
          if p.args?.preview == true {peek = target}
          else {openDefinition(target,id:p.args?.requestID)}
        }
      default: break
      }
      status = "接続済み"
      if let accepted { pending.removeAll { $0.id == accepted } }
      result["path"] = reading.path
      result["version"] = reading.version
      result["tab"] = reading.tab.rawValue
      result["diagramId"] = current?.uuidString
      result["count"] = entries.count
    } catch {
      result["error"] = error.localizedDescription
      status = error.localizedDescription
    }
  }
}
