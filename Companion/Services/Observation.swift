import SwiftUI

struct GitChange: Decodable, Identifiable, Equatable {
  var id: String { path }
  let path, state: String
  let from, note: String?
  let plus, minus: Int?
}

struct ObserveKey: Hashable {
  let scope, path: String
  let diagram: UUID?
  let tab: ReaderTab
  let live: Bool
  let ignore: Bool
}

extension Model {
  func observe() {
    guard features.contains("observe"), !disconnected, !workspace.isEmpty,
          requests["observe"] == nil else { return }
    var paths = [String]()
    if reading.tab == .diagram, let page {
      let all = page.revisions.keys.sorted()
      if !all.isEmpty {
        if watchCursor >= all.count { watchCursor = 0 }
        paths = Array(all.dropFirst(watchCursor).prefix(4))
        watchCursor += paths.count
      }
    } else if reading.tab == .code && !reading.path.isEmpty {
      paths = [reading.path]
    }
    request("observe",["paths":paths,"path":reading.path,"changes":reading.tab == .diff,"ignore":ignoreSpaces])
  }

  func applyObservation(_ p:Packet) {
    if let error = p.error { watchWarning = error; return }
    branch = p.branch.flatMap { $0.isEmpty ? nil : $0 }
    if reading.tab == .diff {
      changes = p.changes ?? []
      gitError = p.gitError
    }
    if reading.tab == .diagram {
      for (file,version) in p.versions ?? [:] where page?.revisions[file] != nil {
        checkedVersions[file] = version
        if snippet?.path == file && page?.revisions[file] != version { cancelSnippet() }
      }
      return
    }
    let value = reading.tab == .diff ? p.patchVersion : p.versions?[reading.path]
    guard let value, !reading.version.isEmpty else { return }
    if value != reading.version || (reading.tab == .diff && reading.diffHead != nil && p.head != reading.diffHead) {
      reading.share = false
      watchWarning = value == "unavailable" ? "参照できません" : "内容が変わりました"
    } else { watchWarning = nil }
  }

  func reloadDocument() {
    guard !reading.path.isEmpty else { return }
    interacted()
    requestVisit(visit)
  }
}

extension Reader {
  var watchKey:ObserveKey {
    ObserveKey(scope:m.scope,path:m.reading.path,diagram:m.current,tab:m.reading.tab,
      live:scenePhase != .background && !m.disconnected && !m.switching,ignore:m.ignoreSpaces)
  }
  func monitor() async {
    m.cancelRequest("observe")
    m.checkedVersions = [:]
    m.watchCursor = 0
    m.watchWarning = nil
    guard watchKey.live, let query = branchQuery else { m.branch = nil; return }
    while !Task.isCancelled {
      if m.features.contains("observe") { m.observe() }
      else {
        let value = await query.read()
        guard !Task.isCancelled else { return }
        m.branch = value
      }
      do { try await Task.sleep(for:.seconds(10)) } catch { return }
    }
  }

  var changesPanel: some View {
    VStack(alignment:.leading) {
      HStack {
        Text("変更 · \(m.changes.count)").font(.headline)
        Spacer()
        Button("更新",systemImage:"arrow.clockwise"){m.observe()}.labelStyle(.iconOnly)
      }
      if let error = m.gitError { Text(error).foregroundStyle(.secondary) }
      else if m.changes.isEmpty { Text("変更なし").foregroundStyle(.secondary) }
      ScrollView {
        LazyVStack(alignment:.leading) {
          ForEach(m.changes) { change in
            Button {
              m.interacted()
              m.request("show_diff",["path":change.path])
              if compactWindow { sidebar = false }
            } label: {
              VStack(alignment:.leading,spacing:3) {
                HStack {
                  Text(verbatim:change.state).font(.system(.caption,design:.monospaced)).foregroundStyle(Color.accentColor)
                  Text(verbatim:change.path).lineLimit(1).truncationMode(.middle)
                  Spacer()
                  if let plus = change.plus, let minus = change.minus {
                    Text("+\(plus)").foregroundStyle(.green)
                    Text("−\(minus)").foregroundStyle(.red)
                  }
                }
                if let from = change.from { Text("← "+from).font(.caption).lineLimit(1) }
                if let note = change.note { Text(note).font(.caption).foregroundStyle(.secondary) }
              }.padding(5).background(m.reading.path == change.path ? Color.accentColor.opacity(0.16) : .clear,in:RoundedRectangle(cornerRadius:6))
            }.buttonStyle(.plain).help(change.path)
          }
        }
      }
    }
  }
}
