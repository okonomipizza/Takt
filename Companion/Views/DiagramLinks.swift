import SwiftUI

struct DiagramLink: Identifiable {
  let diagram: UUID
  let node, name, version: String
  let line, end: Int
  var id: String { diagram.uuidString + node }
}

extension Model {
  func indexLinks() {
    guard let store, reading.tab == .code, !reading.path.isEmpty else { links = []; return }
    do {
      links = try store.references(to:reading.path).compactMap { row in
        guard let id = UUID(uuidString:row[0]), let line = Int(row[4]), line > 0 else {return nil}
        return DiagramLink(diagram:id,node:row[1],name:row[2]+" · "+row[3],version:row[6],
                           line:line,end:Int(row[5]) ?? line)
      }
    } catch { links = []; status = error.localizedDescription }
  }

  func openLink(_ link: DiagramLink) {
    guard links.contains(where:{$0.id == link.id}) else {return}
    do {
      let from = visit
      try saveBeforeLeaving()
      try load(link.diagram)
      cancelRequest()
      interacted()
      if link.version == reading.version { camera.node = link.node }
      else { navigationNotice = "以前の版の図解です" }
      trail.push(from)
      reading.tab = .diagram
      reading.share = false
      reading.wide = false
      save()
    } catch { status = error.localizedDescription }
  }

  func revisionLabel(_ path:String) -> String? {
    guard let v = checkedVersions[path], let expected = page?.revisions[path] else {return "未確認"}
    if v == "unavailable" {return "参照不可"}
    return v == expected ? nil : "変更あり"
  }
}

extension Reader {
  var linkMenu: some View {
    Menu {
      ForEach(m.links) { link in
        Button(link.name + " · \(link.line)–\(link.end)" + (link.version == m.reading.version ? "" : " · 過去の版")) { m.openLink(link) }
      }
    } label: { Label("関連図解",systemImage:"point.3.connected.trianglepath.dotted") }
    .help("このファイルに関連する図解")
  }

  func revisions(_ id:UUID, _ page:CompanionDiagrams.Snapshot) -> some View {
    let children = m.entries.filter { $0.parent == id }
    let files = page.revisions.keys.sorted()
    let changed = files.filter {m.revisionLabel($0) == "変更あり"}
    return Menu {
      ForEach(children) { child in
        Button("改訂版 · " + child.title + " · " + child.id.uuidString.prefix(6)) {
          attempt { try m.saveBeforeLeaving(); try m.load(child.id) }
        }
      }
      ForEach(files,id:\.self) { file in
        Text((m.revisionLabel(file) ?? "一致") + " · " + file)
      }
      Button("参照を再確認") { m.observe() }.disabled(!m.features.contains("observe"))
      Button("図IDと変更された参照をコピー") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(([id.uuidString] + changed).joined(separator:"\n"),forType:.string)
      }
    } label: {
      Label(children.isEmpty ? "参照" : "改訂 \(children.count)",
            systemImage:changed.isEmpty ? "list.bullet" : "exclamationmark.triangle.fill")
        .foregroundStyle(changed.isEmpty ? Color.secondary : Color.orange)
    }.fixedSize()
  }
}
