import SwiftUI

typealias LocalState<T> = SwiftUI.State<T>

extension Color {
  static let mintInk = Color.mint
  static let roseInk = Color.pink
}
struct Reader: View {
  var branchQuery: BranchQuery? {
    guard !m.workspace.isEmpty, !m.disconnected, !m.switching else { return nil }
    if let project = m.remote {
      guard let socket = connections.online[project.destination] else { return nil }
      return BranchQuery(root:m.workspace,remote:project,socket:socket)
    }
    guard m.local else { return nil }
    return BranchQuery(root:m.workspace,remote:nil,socket:nil)
  }
  @ObservedObject var connections = SSHConnections.shared
  func restoreRemote() {
    guard let target = m.remote, m.disconnected, !m.switching, !m.authenticating,
      let socket = connections.online[target.destination],
      m.process.arguments?.dropFirst().first != socket else { return }
    m.connect(target)
  }
  @ViewBuilder func reconnectButton(_ project: SSHProject) -> some View {
    if connections.online[project.destination] != nil {
      Button("ワークスペースを開き直す") { m.connect(project) }
    }
  }
  @ObservedObject var m: Model
  @AppStorage("diagramWidth") var panelWidth = 0.50
  @AppStorage("diagramHeight") var panelHeight = 0.60
  @LocalState var linkLine: Int?
  @LocalState var nodeTap: Task<Void,Never>?
  @LocalState var previewHidden = false
  @LocalState var position = ScrollPosition()
  func attempt(_ f: () throws -> Void) {
    do { try f() } catch { m.status = error.localizedDescription }
  }
  @Environment(\.scenePhase) var scenePhase
  @LocalState var compactWindow = false
  @LocalState var selectionY: CGFloat = 0
  @LocalState var topLine = 1
  @LocalState var enteredFull = false
  @AppStorage("stickyScope") var sticky = true
  @LocalState var sidebar = true
  @LocalState var sshForm: SSHSheet?
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @LocalState var foldedHosts = Set<String>()
  @LocalState var showingFiles = false

  var readingPanel: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        if let project = m.remote, m.disconnected {
          ContentUnavailableView {
            Label(connections.recovery[project.destination] == .paused ? "SSH 接続を一時停止中" :
              connections.recovery[project.destination] == .retrying ? "マシンに再接続中" : "リモートのコードを開けません", systemImage: "network.slash")
          } description: {
            Text(verbatim: project.destination + " · " + project.root + "\n" +
              (connections.recovery[project.destination] == nil ? m.status : "サイドバーのマシン名の左で接続を操作できます"))
          } actions: {
            reconnectButton(project)
          }
        } else if m.reading.tab == .diagram {
          diagram
        } else if m.reading.tab == .diff {
          SplitDiff(m:m)
        } else if m.reading.text.isEmpty {
          ContentUnavailableView(
            m.reading.tab == .diff ? "差分なし" : "コードを待っています",
            systemImage: "chevron.left.forwardslash.chevron.right")
        } else {
          VStack(spacing:0) {
            if sticky && m.reading.tab == .code {
              VStack(alignment:.leading,spacing:0) {
                ForEach(m.symbols.filter{$0.start < topLine && $0.end >= topLine}.suffix(2)) { row in
                  Button { m.jump(row.start) } label: {
                    Text(verbatim:"\(row.start)   " + row.label).font(.system(.body,design:.monospaced))
                      .lineLimit(1).frame(maxWidth:.infinity,alignment:.leading).padding(4)
                  }.buttonStyle(.plain).background(.bar)
                }
              }
            }
          SourceReader(
            text: m.reading.text, diff: m.reading.tab == .diff, size: NSFont.systemFontSize, accent: .indigo,
            selection: Binding(get:{m.reading.selection},set:{ value in
              m.interacted()
              m.reading.share = false
              m.reading.selection = value
              m.manualSelection = value != nil
            }), offset:Binding(get:{m.reading.offset},set:{m.interacted();m.reading.offset = $0}), sourcePath:m.reading.path,
            shared:m.reading.share, navigate:{ m.navigate(forward:$0) },
            diagramRows:Set(m.links.filter{$0.version == m.reading.version}.map(\.line)),
            cacheID:m.reading.version.isEmpty ? "" : m.worktree.uuidString + ":" + m.reading.path + ":" + m.reading.version,
            onSymbols:{ m.symbols = $0 }, onVisible:{ if topLine != $0 {topLine = $0} },
            definition:m.reading.path.hasSuffix(".go") ? { m.definition($0,preview:$1) } : nil,
            anchor:{selectionY = $0}, onPan:{m.gesture("source",active:$0)}, didReveal:{m.reading.offset = $0}, preview:m.previewRange, onMarker:{ linkLine = $0 }
          )
          .id(m.reading.identity)
          .overlay {
            GeometryReader { geo in
              selectionTools.position(x:geo.size.width/2,y:min(max(30,selectionY > 65 ? selectionY-32 : selectionY+46),max(30,geo.size.height-30)))
            }
          }
          .popover(isPresented: Binding(get:{linkLine != nil},set:{if !$0 {linkLine=nil}})) {
            VStack(alignment:.leading) {
              ForEach(m.links.filter{$0.version == m.reading.version && $0.line == linkLine}) { link in
                Button(link.name + " · " + String(link.diagram.uuidString.prefix(6))) {
                  linkLine = nil
                  m.openLink(link)
                }
              }
            }.padding()
          }
          .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
          }
        }
      }

    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .padding(m.reading.tab == .diagram || m.reading.wide ? 12 : 5)
      .background(Color(nsColor:.textBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
      .clipShape(RoundedRectangle(cornerRadius: 14))
  }
  var body: some View {
    VStack(spacing: 6) {
      notices
      if let hit = m.peek {
        VStack(alignment:.leading) {
          HStack {
            Text(verbatim:hit.path + " · " + String(hit.line)).lineLimit(1)
            Spacer()
            Button("定義へ") {m.openDefinition(hit)}.keyboardShortcut(.return,modifiers:.command)
            Button("閉じる") {m.peek = nil}
          }
          Text(verbatim:hit.excerpt ?? "").font(.system(.body,design:.monospaced)).lineLimit(6).textSelection(.enabled)
        }.padding(8).background(.bar,in:RoundedRectangle(cornerRadius:10))
      }
      if let mode = m.lookup { LookupPanel(m:m,mode:mode).id(mode) }
      if let path = m.loadingPath {
        HStack {
          ProgressView().controlSize(.small)
          Text(verbatim: path).lineLimit(1).truncationMode(.middle)
          Button("中止") { m.cancelRequest() }
        }
      }
      GeometryReader { geo in
        let compact = geo.size.width + 16 < 700
        ZStack(alignment: .leading) {
          HStack(spacing: 10) {
            if sidebar && !compact && !m.reading.wide { projectsPanel(compact: false) }
            readingPanel
          }
          if sidebar && compact && !m.reading.wide {
            Color.black.opacity(0.15).onTapGesture { sidebar = false }
            projectsPanel(compact: true).shadow(radius: 6)
          }
        }.clipShape(RoundedRectangle(cornerRadius: 16))
          .onChange(of:compact,initial:true) { _,v in
            compactWindow = v
            if v && !m.reading.path.isEmpty {sidebar = false}
          }
          .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: sidebar)
      }
    }.padding(8).frame(minWidth: 500, minHeight: 440)
      .toolbar { readerToolbar }
      .toolbar(removing:.title)
      .sheet(item: $sshForm) { sheet in
        SSHFolderPicker(knownHost:sheet.host) { project in
          showingFiles = true
          if let space = sheet.space { m.bind(space,to:project.root) } else { m.connect(project) }
        }
      }
      .onChange(of:m.reading.identity) { _,_ in topLine = 1; m.peek = nil; m.closeLookup() }
      .onChange(of:m.reading.tab) { _,_ in m.peek = nil; m.closeLookup(); m.manualSelection = false }
      .onChange(of:m.scope) { _,_ in m.closeLookup() }
      .onAppear { m.start() }
      .task(id:LinkKey(scope:m.scope,path:m.reading.path,tab:m.reading.tab,count:m.entries.count)) { m.indexLinks() }
      .task(id:watchKey) { await monitor() }
      .onChange(of:scenePhase) { _,phase in if phase == .active { m.observe() } }
      .onChange(of:m.reading.tab) { _,tab in if tab == .diff { showingFiles = true } }
      .onChange(of:connections.online) { _,_ in restoreRemote() }
      .onChange(of:m.disconnected) { _,_ in restoreRemote() }
      .task(id: m.camera) {
        try? await Task.sleep(for: .milliseconds(250))
        if !Task.isCancelled && m.reading.tab == .diagram { m.save() }
      }
      .onChange(of: m.reading.wide) { _, wide in
        guard let w = NSApp.mainWindow else {return}
        if wide { enteredFull = !w.styleMask.contains(.fullScreen) }
        if enteredFull && w.styleMask.contains(.fullScreen) != wide { w.toggleFullScreen(nil) }
        if !wide {enteredFull = false}
      }
      .onExitCommand { if m.peek != nil {m.peek = nil} else if m.lookup != nil { m.closeLookup() } else if m.manualSelection { m.manualSelection = false } else { m.reading.wide = false } }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification))
    { _ in m.reading.wide = false }
      .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification))
    { _ in
      m.save()
      try? m.input.fileHandleForWriting.close()
      SSHConnections.shared.closeAll()
    }
      .onDisappear {
        m.save()
        m.reading.share = false
      }
  }
}

private struct LinkKey: Equatable { let scope, path:String; let tab:ReaderTab; let count:Int }
