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
  @LocalState var position = ScrollPosition()
  func attempt(_ f: () throws -> Void) {
    do { try f() } catch { m.status = error.localizedDescription }
  }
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
        } else if m.reading.wide {
          split
        } else if m.reading.text.isEmpty {
          ContentUnavailableView(
            m.reading.tab == .diff ? "差分なし" : "コードを待っています",
            systemImage: "chevron.left.forwardslash.chevron.right")
        } else {
          SourceReader(
            text: m.reading.text, diff: m.reading.tab == .diff, size: NSFont.systemFontSize, accent: .indigo,
            selection: $m.reading.selection, sourcePath: m.reading.path
          )
          .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
      }

    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .padding(m.reading.tab == .diagram || m.reading.wide ? 12 : 5)
      .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
      .clipShape(RoundedRectangle(cornerRadius: 14))
  }
  var body: some View {
    VStack(spacing: 12) {
      HStack {
        if m.process.executableURL == nil { Button("フォルダを選択") { m.choose { showingFiles = true } } }
        if !m.reading.wide {
          Button {
            sidebar.toggle()
          } label: {
            Image(systemName: "sidebar.left").foregroundStyle(
              sidebar ? Color.accentColor : Color.primary)
          }.help("プロジェクトとファイル").accessibilityLabel("プロジェクトとファイル").keyboardShortcut(
            "e", modifiers: [.command, .option])
          ForEach(ReaderTab.allCases, id: \.self) { tab in
            Button(tab.title) {
              guard m.save() else { return }
              m.reading.share = false
              if tab == .diagram || m.reading.path.isEmpty {
                m.reading.tab = tab
                m.reading.wide = false
              } else {
                m.request(tab == .code ? "show_code" : "show_diff", ["path": m.reading.path])
              }
            }.foregroundStyle(tab == m.reading.tab ? Color.indigo : Color.primary)
          }
        }
        Spacer()
        WorkspaceLocation(query:branchQuery,path:m.reading.path.isEmpty ? m.workspace : m.reading.path).id(branchQuery)
        if m.reading.tab == .diff { Button(m.reading.wide ? "元に戻す" : "左右に拡大") { m.reading.wide.toggle() } }
      }
      GeometryReader { geo in
        let compact = geo.size.width < 700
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
          .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: sidebar)
      }
      HStack {
        if let project = m.remote {
          Label(project.destination, systemImage: "network").lineLimit(1)

        }
        if let warning = m.saveWarning {
          Button(warning + " · 再試行") { m.save() }.foregroundStyle(.orange)
        } else if let project = m.remote, let state = connections.recovery[project.destination] {
          Text(state == .paused ? "一時停止中" : "SSH 再接続中")
        } else { Text(m.status) }
        Spacer()
        Text((m.workspace as NSString).lastPathComponent).foregroundStyle(.secondary)
        if m.reading.tab == .code && !m.reading.lastPath.isEmpty {
          Button("戻る") { m.request("show_code", ["path": m.reading.lastPath]) }
        }
        if m.reading.tab == .code && m.reading.path.hasSuffix(".go") {
          Button("定義へ") {
            if case .selection(let r) = m.reading.selection?.indices, let n = m.range?.first {
              let prefix = m.reading.text[..<r.lowerBound]
              let col =
                prefix.suffix(
                  from: prefix.lastIndex(of: "\n").map { prefix.index(after: $0) }
                    ?? prefix.startIndex
                ).utf8.count + 1
              m.request("resolve_symbol", ["path": m.reading.path, "line": n, "column": col])
            }
          }.disabled(m.range == nil)
        }
        if m.reading.tab == .code {
          Toggle("選択を共有", isOn: $m.reading.share).toggleStyle(.switch).disabled(m.range == nil && !m.reading.share)
        }
      }.font(.caption)
    }.padding().frame(minWidth: 500, minHeight: 440)
      .sheet(item: $sshForm) { sheet in
        SSHFolderPicker(knownHost:sheet.host) { project in
          showingFiles = true
          if let space = sheet.space { m.bind(space,to:project.root) } else { m.connect(project) }
        }
      }
      .onAppear { m.start() }
      .onChange(of:connections.online) { _,_ in restoreRemote() }
      .onChange(of:m.disconnected) { _,_ in restoreRemote() }
      .task(id: m.camera) {
        try? await Task.sleep(for: .milliseconds(250))
        if !Task.isCancelled && m.reading.tab == .diagram { m.save() }
      }
      .onChange(of: m.reading.wide) { _, wide in
        if let w = NSApp.windows.first(where: { $0.isVisible }),
          w.styleMask.contains(.fullScreen) != wide
        {
          w.toggleFullScreen(nil)
        }
      }
      .onExitCommand { m.reading.wide = false }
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
