import SwiftUI

enum FollowMode: String, CaseIterable {
  case follow = "Follow", auto = "Auto", pin = "Pin"
}

struct PendingView: Identifiable {
  let id = UUID()
  let thread, action, path, version: String
  let line, end: Int?
  let diagram: UUID?
  var label: String {
    let subject = diagram != nil ? "図解" : path.isEmpty ? "会話" : path
    return String(thread.suffix(8)) + " · " + subject
  }
}

extension Model {
  func gesture(_ id:String,active:Bool) {
    if active { scrolling.insert(id) }
    else if scrolling.remove(id) != nil {interacted()}
  }

  func interacted() { lastInteraction = .now }

  func shouldHold(at now:ContinuousClock.Instant = .now) -> Bool {
    switch followMode {
    case .follow: false
    case .pin: true
    case .auto: !scrolling.isEmpty || lookup != nil || manualSelection || reading.share || (lastInteraction.map { $0.duration(to:now) < .seconds(8) } ?? false)
    }
  }

  func hold(_ p: Packet, thread id: String, action: String) throws -> Dict {
    guard p.canDefer == true else { throw Failure("表示は固定中です。クライアントを更新してください") }
    guard pending.count < 20 else { throw Failure("保留中の表示を整理してください") }
    var diagram: UUID?
    if action == "show_diagram" {
      let store = try diagramStore(for:id)
      guard let db else {throw Failure("DB unavailable")}
      diagram = try db.transaction {
        let uuid = try appendDiagram(p, to:store, select:false)
        try db.run("INSERT OR IGNORE INTO reader_sessions(scope,title) VALUES(?,?)",
                   [worktree.uuidString+id,"保存済みの図解"])
        return uuid
      }
      try refreshSessions()
      if id == thread { entries = try store.entries() }
    }
    let item = PendingView(thread:id,action:action,path:p.args?.path ?? "",version:p.version ?? "",
                           line:p.args?.line,end:p.args?.end,diagram:diagram)
    pending.append(item)
    var response: Dict = ["deferred":true, "pendingId":item.id.uuidString]
    if let diagram { response["diagramId"] = diagram.uuidString }
    return response
  }

  func appendDiagram(_ p:Packet, to store:CompanionDiagrams, select:Bool) throws -> UUID {
    guard let raw = p.args?.diagram else { throw Failure("図解がありません") }
    let parent = p.args?.parent.flatMap(UUID.init(uuidString:))
    guard p.args?.parent == nil || parent != nil else { throw Failure("親IDが無効です") }
    guard let artifact = Artifact.decode(raw), artifact.content.nodes.allSatisfy({ $0.excerpt == nil })
    else { throw Failure("図解にはコード本文を含めないでください") }
    return try store.append(raw, revisions:p.versions ?? [:], parent:parent, selectNew:select)
  }

  func openPending(_ item: PendingView) {
    interacted()
    guard pending.contains(where:{$0.id == item.id}) else { return }
    do {
      if let diagram = item.diagram {
        try saveBeforeLeaving()
        let target = try diagramStore(for:item.thread)
        cancelRequest()
        try target.select(diagram)
        try adopt(target,thread:item.thread)
        reading.tab = .diagram
        reading.share = false
        reading.wide = false
        save()
      } else if item.action == "open_view" {
        if item.thread != thread { try activate(item.thread); try restoreSession() }
      } else {
        var args: Dict = ["path":item.path, "pendingID":item.id.uuidString]
        if item.action == "show_diff" {args["ignore"] = false}
        args["line"] = item.line
        args["end"] = item.end
        request(item.action,args)
        return
      }
      pending.removeAll { $0.id == item.id }
    } catch { status = error.localizedDescription }
  }
}

extension Reader {
  var followMenu: some View {
    Menu {
      Picker("エージェントに追従",selection:$m.followMode) {
        ForEach(FollowMode.allCases,id:\.self) { mode in Text(mode.rawValue).tag(mode) }
      }
      if !m.sessions.isEmpty {
        Menu("会話の閲覧履歴") {
          ForEach(m.sessions) { item in
            Button(item.label) {m.selectSession(item.id)}
          }
        }
      }
      if !m.pending.isEmpty {
        Divider()
        ForEach(m.pending) { item in
          Menu(item.label) {
            Button("開く") { m.openPending(item) }
            Button("一覧から外す") { m.pending.removeAll { $0.id == item.id } }
          }
        }
      }
    } label: {
      Label(m.pending.isEmpty ? m.followMode.rawValue : "保留 \(m.pending.count)件",
            systemImage:m.pending.isEmpty ? (m.followMode == .pin ? "pin.fill" : "scope") : "tray.full.fill")
      .labelStyle(.iconOnly).badge(m.pending.count)
    }.help("Follow は常に追従、Auto は手動操作後8秒と選択中に保留、Pin は表示を固定")
  }
}
