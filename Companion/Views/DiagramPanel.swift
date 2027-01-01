import SwiftUI

extension Reader {
  func restoreSnippet() {
    m.cancelSnippet()
    guard let page = m.page,
      let node = page.diagram.content.nodes.first(where: { $0.id == m.camera.node }),
      let file = node.file
    else { return }
    m.requestSnippet(
      [
        "path": file, "line": node.line ?? 1, "end": node.endLine ?? node.line ?? 1,
        "expected": page.revisions[file] ?? "",
      ])
  }
  var diagram: some View {
    VStack {
      if let id = m.current, let page = m.page {
        CompanionDiagramHistoryBar(
          entries: m.entries, current: id,
          select: { target in
            attempt {
              try m.saveBeforeLeaving()
              try m.load(target)
            }
          },
          bookmark: { target in
            attempt {
              try m.store?.toggleBookmark(target)
              m.entries = try m.store?.entries() ?? []
            }
          })
        HStack {
          Text(page.diagram.title).font(.title3.bold())
          Spacer()
          Slider(value: $m.camera.zoom, in: 0.5...2).frame(width: 100)
        }
        ScrollView([.vertical, .horizontal]) {
          DiagramCanvas(item:page.diagram,selected:m.camera.node,zoom:m.camera.zoom){ node in
            m.camera.node=node.id
            m.save()
            restoreSnippet()
          }.containerRelativeFrame(.horizontal){width,_ in max(width,360*m.camera.zoom)}
        }
        .onScrollGeometryChange(for: CGPoint.self) {
          $0.contentOffset
        } action: { _, point in
          m.camera.x = point.x
          m.camera.y = point.y
        }
        .scrollPosition($position)
        .onChange(of: id, initial: true) { _, _ in
          position.scrollTo(point: CGPoint(x: m.camera.x, y: m.camera.y))
          restoreSnippet()
        }
        if let snippet = m.snippet {
          Divider()
          Button(snippet.path + " ↗") {
            m.request("show_code", ["path": snippet.path, "line": snippet.start, "end": snippet.end])
          }
          SourceReader(
            text: snippet.text, diff: false, size: NSFont.systemFontSize, accent: .indigo,
            selection: .constant(nil), sourcePath: snippet.path, firstLine: snippet.start
          ).frame(height: 120).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
      } else {
        ContentUnavailableView("図解を待っています", systemImage: "point.3.connected.trianglepath.dotted")
      }
    }
  }
}
