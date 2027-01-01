import SwiftUI

extension Reader {
  func restoreSnippet(open: Bool = false) {
    m.cancelSnippet()
    guard let page = m.page,
          let node = page.diagram.content.nodes.first(where: { $0.id == m.camera.node }),
          let path = node.file, let version = page.revisions[path] else { return }
    let args:Dict = ["path":path, "line":node.line ?? 1, "end":node.endLine ?? node.line ?? 1, "expected":version]
    if open { m.interacted(); m.request("show_code",args) }
    else { m.requestSnippet(args) }
  }

  @ViewBuilder func diagramHeader(_ id:UUID, _ page:CompanionDiagrams.Snapshot) -> some View {
    CompanionDiagramHistoryBar(entries:m.entries,current:id,select:{ target in
      attempt {
        try m.saveBeforeLeaving()
        m.interacted()
        try m.load(target)
      }
    }, bookmark:{ target in
      attempt {
        try m.store?.toggleBookmark(target)
        m.entries = try m.store?.entries() ?? []
      }
    })
    HStack {
      Text(page.diagram.title).font(.title3.bold()).lineLimit(1).help(page.diagram.title)
      Spacer()
      revisions(id,page)
      if m.snippet != nil {
        Button(previewHidden ? "抜粋を表示" : "抜粋を閉じる",
               systemImage:previewHidden ? "rectangle.split.2x1" : "rectangle") {
          previewHidden.toggle()
        }.labelStyle(.iconOnly)
      }
      Slider(value:$m.camera.zoom,in:0.5...2).frame(width:90).accessibilityLabel("図の倍率")
    }
  }

  func canvas(_ page: CompanionDiagrams.Snapshot) -> some View {
    ScrollView([.vertical,.horizontal]) {
      DiagramCanvas(item:page.diagram,revision:{m.revisionLabel($0)},selected:m.camera.node,zoom:m.camera.zoom) { node in
        m.interacted()
        m.cancelRequest()
        m.camera.node = node.id
        m.save()
        previewHidden = false
        nodeTap?.cancel()
        let double = NSApp.currentEvent.map { $0.type == .leftMouseUp && $0.clickCount == 2 } ?? false
        if double { restoreSnippet(open:true); return }
        m.cancelSnippet()
        let origin = m.current
        nodeTap = Task {
          try? await Task.sleep(for:.seconds(NSEvent.doubleClickInterval))
          guard !Task.isCancelled, origin == m.current, m.camera.node == node.id else { return }
          restoreSnippet()
        }
      }.containerRelativeFrame(.horizontal){ width,_ in max(width,360*m.camera.zoom) }
    }
    .onScrollGeometryChange(for:CGPoint.self) { $0.contentOffset } action: { _,point in
      m.camera.x = point.x
      m.camera.y = point.y
    }
    .onDisappear {m.gesture("DiagramPanel",active:false)}.onScrollPhaseChange { _,phase in m.gesture("DiagramPanel",active:phase == .interacting || phase == .decelerating) }
    .scrollPosition($position)
  }

  func excerpt(_ snippet:Snippet) -> some View {
    VStack(alignment:.leading,spacing:4) {
      Button("\(snippet.path) · \(snippet.start)–\(snippet.end) ↗") { restoreSnippet(open:true) }
        .lineLimit(1).truncationMode(.middle).keyboardShortcut(.return,modifiers:[.command])
      SourceReader(text:snippet.text,diff:false,size:NSFont.systemFontSize,accent:.indigo,
                   selection:.constant(nil),sourcePath:snippet.path,firstLine:snippet.start)
        .clipShape(RoundedRectangle(cornerRadius:9))
    }
  }

  var diagram: some View {
    VStack {
      if let id = m.current, let page = m.page {
        diagramHeader(id,page)
        GeometryReader { geo in
          let horizontal = geo.size.width >= 730
          let axis = horizontal ? AnyLayout(HStackLayout(spacing:0)) : AnyLayout(VStackLayout(spacing:0))
          let length = max(1,(horizontal ? geo.size.width : geo.size.height) - 10)
          let ratio = horizontal ? panelWidth : panelHeight
          let boundary = max(0.28,min(0.75,ratio)) * length
          let visible = !previewHidden && m.snippet != nil && geo.size.height >= 160
          axis {
            canvas(page)
              .frame(width:visible && horizontal ? boundary : nil,height:visible && !horizontal ? boundary : nil)
              .frame(maxWidth:.infinity,maxHeight:.infinity)
            if visible, let snippet = m.snippet {
              Capsule().fill(.secondary.opacity(0.4))
                .frame(width:horizontal ? 3 : 38,height:horizontal ? 38 : 3)
                .frame(width:horizontal ? 10 : nil,height:horizontal ? nil : 10)
                .contentShape(Rectangle())
                .gesture(DragGesture(coordinateSpace:.named("diagramSplit")).onChanged { event in
                  let r = max(0.28,min(0.75,(horizontal ? event.location.x : event.location.y)/length))
                  if horizontal { panelWidth = r } else { panelHeight = r }
                })
                .accessibilityLabel("抜粋の境界")
              excerpt(snippet)
                .frame(width:horizontal ? length-boundary : nil,height:horizontal ? nil : length-boundary)
            }
          }.coordinateSpace(name:"diagramSplit")
        }
        .onChange(of:id,initial:true) { _,_ in
          nodeTap?.cancel()
          position.scrollTo(point:CGPoint(x:m.camera.x,y:m.camera.y))
          restoreSnippet()
        }
        .onDisappear { nodeTap?.cancel() }
      } else if !m.entries.isEmpty {
        List(m.entries) { item in
          Button(item.title + " · " + String(item.id.uuidString.prefix(6))) {
            attempt { try m.load(item.id); m.save() }
          }
        }
      } else {
        ContentUnavailableView("図解を待っています",systemImage:"point.3.connected.trianglepath.dotted")
      }
    }
  }
}
