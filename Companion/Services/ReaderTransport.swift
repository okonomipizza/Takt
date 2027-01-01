import SwiftUI

typealias Dict = [String: Any]
struct FileItem: Decodable {
  let name: String
  let file: Bool
}
struct Packet: Decodable, Sendable {
  struct Args: Decodable, Sendable {
    var path, diagram, parent, expected, snippetID: String?
    var line, end: Int?
  }
  var thread, action, text, error, ready, version: String?
  var ack: String?
  var args: Args?
  var versions: [String: String]?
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
  func request(_ action: String, _ args: Dict) {
    send(["thread": thread.isEmpty ? "local-browser" : thread, "action": action, "args": args])
  }
  func cancelSnippet() {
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
      guard let id = p.thread, !id.isEmpty, let action = p.action else {
        throw Failure("会話を特定できません")
      }
      let switched = id != thread
      if switched {
        guard p.ack != nil || (thread.isEmpty && id == "local-browser"),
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
        if let expected = a?.expected, expected != p.version { throw Failure("図の作成時からファイルが変わりました") }
        if a?.expected != nil {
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
        let path = a?.path ?? ""
        let previous = reading.path == path ? reading.lastPath : reading.path
        reading = ReadingState(path: path, text: body, version: p.version ?? "",
                               tab: action == "show_code" ? .code : .diff,
                               wide: action == "show_diff" && reading.wide,
                               selection: next, lastPath: previous)
        revealPath()
        save()
      case "show_diagram":
        guard let raw = a?.diagram else { throw Failure("図解がありません") }
        let parent = a?.parent.flatMap(UUID.init(uuidString:))
        guard a?.parent == nil || parent != nil else { throw Failure("親IDが無効です") }
        guard let artifact = Artifact.decode(raw),
          artifact.content.nodes.allSatisfy({ $0.excerpt == nil })
        else { throw Failure("図解にはコード本文を含めないでください") }
        let target = try diagramStore(for: id)
        try saveBeforeLeaving()
        try target.append(raw, revisions: p.versions ?? [:], parent: parent)
        try adopt(target, thread: id)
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
        if p.ack == nil, let raw = p.text, raw.hasPrefix(workspace + "/") {
          let parts = raw.dropFirst(workspace.count + 1).split(separator: ":")
          guard parts.count >= 2, let number = Int(parts[1]) else { throw Failure("定義が見つかりません") }
          request("show_code", ["path": String(parts[0]), "line": number])
        }
      default: break
      }
      status = "接続済み"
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
