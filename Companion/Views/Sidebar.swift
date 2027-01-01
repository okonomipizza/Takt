import SwiftUI

struct MachineHeading: View {
  let host: String
  let folded: Bool
  let toggle: () -> Void
  let add: () -> Void
  @ObservedObject var pool = SSHConnections.shared
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var body: some View {
    let state = pool.recovery[host]
    let running = state == .retrying
    let connected = pool.online[host] != nil
    let hint = running ? "自動再接続を一時停止" : "自動再接続を再開"
    HStack(spacing:4) {
      Button(action:toggle) {
        Image(systemName:folded ? "chevron.right" : "chevron.down").font(.caption2).frame(width:12,height:24)
      }.accessibilityLabel(folded ? "展開" : "折りたたむ")
      if state != nil && !connected {
        Button {
          if running { pool.pause(host) } else { pool.retry(host,immediately:true) }
        } label: {
          TimelineView(.animation(minimumInterval:1/30,paused:!running || reduceMotion)) { tick in
            ZStack {
              Circle().stroke(Color.secondary.opacity(0.22),lineWidth:1.5)
              if running {
                Circle().trim(from:0,to:0.7).stroke(.red,style:StrokeStyle(lineWidth:1.6,lineCap:.round))
                  .rotationEffect(.degrees(reduceMotion ? 0 : tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:1.2)*300))
              }
              Image(systemName:running ? "pause.fill" : "play.fill").font(.system(size:8))
            }.frame(width:18,height:18)
          }.frame(width:24,height:26).contentShape(Rectangle())
        }.help(hint).accessibilityLabel(hint + " " + host)
      }
      Button(action:toggle) {
        HStack(spacing:5) {
          if host.isEmpty { Image(systemName:"laptopcomputer") }
          TimelineView(.animation(minimumInterval:1/20,paused:!running || reduceMotion)) { tick in
            Text(verbatim:host.isEmpty ? "この Mac" : host).font(.subheadline.bold()).lineLimit(1).truncationMode(.middle)
              .foregroundStyle(running ? Color.red : state == .paused ? Color.secondary : Color.primary)
              .opacity(running && !reduceMotion ? 0.78 + 0.22*cos(tick.date.timeIntervalSinceReferenceDate * 3.5) : 1)
          }
          Spacer(minLength:0)
        }.contentShape(Rectangle())
      }.help(host.isEmpty ? "この Mac" : host)
        .contextMenu {
          if connected {
            Button("SSH 接続を一時停止") { pool.pause(host) }
          }
        }
      Button(action:add) { Image(systemName:"plus.circle") }
        .help("ワークスペースを追加").disabled(state != nil)

    }.padding(.vertical,3).padding(.horizontal,4)
  }
}

struct SidebarMotion {
  var x: CGFloat = 0, y: CGFloat = 0
  var finished = false
  mutating func move(_ dx: CGFloat, _ dy: CGFloat) -> Bool? {
    guard !finished else { return nil }
    x += dx
    y += dy
    if abs(y) > 12 && abs(y) > abs(x) { finished = true }
    guard !finished, abs(x) >= 54, abs(x) > abs(y)*1.6 else { return nil }
    finished = true
    return x < 0
  }
}

struct SidebarSwipe: NSViewRepresentable {
  let navigate: (Bool) -> Void
  final class Sensor: NSView {
    var navigate: ((Bool) -> Void)?
    var monitor: Any?
    var motion = SidebarMotion()
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
      guard window != nil else { return }
      monitor = NSEvent.addLocalMonitorForEvents(matching:[.scrollWheel,.swipe]) { [weak self] event in
        guard let self, let window = self.window, window === event.window,
              window.attachedSheet == nil, window.isKeyWindow,
              self.bounds.contains(self.convert(event.locationInWindow,from:nil)) else { return event }
        if event.type == .swipe {
          guard event.deltaX != 0 else { return event }
          self.navigate?(event.deltaX < 0)
          return nil
        }
        guard event.hasPreciseScrollingDeltas, !event.phase.isEmpty, event.momentumPhase.isEmpty else { return event }
        if event.phase.contains(.began) { self.motion = SidebarMotion() }
        let sign:CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        if let forward = self.motion.move(sign * event.scrollingDeltaX,event.scrollingDeltaY) {
          self.navigate?(forward)
          return nil
        }
        return event
      }
    }
  }
  func makeNSView(context:Context) -> Sensor { Sensor() }
  func updateNSView(_ view:Sensor,context:Context) { view.navigate = navigate }
  static func dismantleNSView(_ view:Sensor,coordinator:()) {
    if let monitor = view.monitor { NSEvent.removeMonitor(monitor); view.monitor = nil }
    view.navigate = nil
  }
}

extension Reader {
  private func emptyRow(_ space:Model.EmptyWorkspace) -> some View {
    Button {
      if space.host.isEmpty {
        m.choose(space:space) { showingFiles = true }
      } else {
        sshForm = SSHSheet(host:space.host,space:space)
      }
    } label: {
      HStack(spacing:6) {
        Image(systemName:"folder.badge.plus").foregroundStyle(.secondary)
        VStack(alignment:.leading,spacing:2) {
          Text(space.name).lineLimit(1)
          Text("フォルダ未設定").font(.caption).foregroundStyle(.secondary)
        }
        Spacer(minLength:0)
        Image(systemName:"chevron.right").font(.caption2).foregroundStyle(.secondary)
      }.padding(7).contentShape(Rectangle())
    }.help("フォルダを指定").padding(.leading,9)
      .contextMenu {
        Button("空のワークスペースを削除",role:.destructive) {
          m.emptySpaces.removeAll { $0.id == space.id }
        }
      }
  }
  private func machine(_ host: String, compact: Bool) -> some View {
    let local = host.isEmpty
    let roots = local ? m.projects : m.remotes.filter { $0.destination == host }.map(\.root)
    return VStack(alignment:.leading,spacing:2) {
      MachineHeading(host:host,folded:foldedHosts.contains(host)) {
        if !foldedHosts.insert(host).inserted { foldedHosts.remove(host) }
      } add: {
        foldedHosts.remove(host)
        if local { m.choose { showingFiles = true } }
        else { sshForm = SSHSheet(host:host) }
      }
      if !foldedHosts.contains(host) {
        ForEach(m.emptySpaces.filter { $0.host == host }) { space in emptyRow(space) }
        ForEach(roots,id:\.self) { root in
          let active = !m.disconnected && m.workspace == root && (local ? m.local : m.remote?.destination == host)
          HStack(spacing:4) {
            Button {
              showingFiles = true
              if !active {
                if local { m.switchProject(root) }
                else { m.connect(SSHProject(destination:host,root:root)) }
              }
            } label: {
              HStack(spacing:6) {
                Image(systemName:active ? "folder.fill" : "folder")
                VStack(alignment:.leading) {
                  Text(verbatim:(root as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                  if roots.filter({ ($0 as NSString).lastPathComponent == (root as NSString).lastPathComponent }).count > 1 {
                    Text(verbatim:root).font(.caption2).lineLimit(1).truncationMode(.middle)
                  }
                }
                Spacer(minLength:0)
                Image(systemName:"chevron.right").font(.caption2).foregroundStyle(.secondary)
              }.contentShape(Rectangle())
            }.help(root).disabled(!local && connections.recovery[host] != nil)
          }.padding(7).foregroundStyle(active ? Color.accentColor : Color.primary)
            .background(Color.accentColor.opacity(active ? 0.14 : 0),in:RoundedRectangle(cornerRadius:9)).padding(.leading,9)
            .contextMenu {
              if active {
                Button("ファイル一覧を更新") {
                  m.request("list", ["path":""])
                  for dir in m.expanded { m.request("list",["path":dir]) }
                }
              }
            }
        }
      }
    }.buttonStyle(.plain)
  }

  private func fileRows(compact: Bool) -> some View {
    LazyVStack(alignment:.leading,spacing:1) {
            ForEach(m.rows) { row in
              Button {
                if row.file {
                  m.interacted()
                  m.request(m.reading.tab == .diff ? "show_diff" : "show_code", ["path": row.id])
                  if compact { sidebar = false }
                } else if m.expanded.contains(row.id) {
                  m.expanded.remove(row.id)
                } else {
                  m.expanded.insert(row.id)
                  m.request("list", ["path": row.id])
                }
              } label: {
                HStack(spacing: 6) {
                  Image(
                    systemName: row.file
                      ? "doc" : m.expanded.contains(row.id) ? "chevron.down" : "chevron.right"
                  ).font(.caption).frame(width: 14)
                  if !row.file { Image(systemName: "folder").foregroundStyle(Color.accentColor) }
                  Text(verbatim: row.name).lineLimit(1).truncationMode(.middle)
                  Spacer(minLength: 0)
                }.padding(.leading, CGFloat(min(7, row.level)) * 10 + 6).padding(.vertical, 6)
                  .background(
                    Color.accentColor.opacity(m.reading.path == row.id ? 0.16 : 0),
                    in: RoundedRectangle(cornerRadius: 7)
                  ).contentShape(Rectangle())
              }.buttonStyle(.plain).help(row.id).id(row.id)
            }
    }
  }
  private func workspacePanel(compact: Bool) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("ワークスペース").font(.headline)
        Spacer()
        Menu {
          Button("この Mac のフォルダを追加") { m.choose { showingFiles = true } }
          Button("SSH で接続…") { sshForm = SSHSheet(host:"") }
        } label: {
          Image(systemName: "plus.circle")
        }.menuStyle(.borderlessButton).fixedSize().help("プロジェクトを追加")
        if compact {
          Button {
            sidebar = false
          } label: {
            Image(systemName: "xmark")
          }
        }
      }.padding(.horizontal, 6).buttonStyle(.plain)
      ScrollView {
        VStack(alignment:.leading,spacing:6) {
          ForEach(Set(m.savedMachines.map(\.destination)).sorted(), id: \.self) { host in
            machine(host,compact:compact)
          }
          machine("",compact:compact)
        }
      }
    }.disabled(m.switching || m.authenticating)
  }
  private func filesPanel(compact: Bool) -> some View {
    VStack(alignment:.leading,spacing:10) {
      HStack {
        Button { showingFiles = false } label: {
          Label("ワークスペース",systemImage:"chevron.left")
        }.help("ワークスペース一覧に戻る")
        Spacer()
        if compact {
          Button { sidebar = false } label: { Image(systemName:"xmark") }
        }
      }.buttonStyle(.plain).padding(.horizontal,5)
      if m.switching || m.authenticating {
        ProgressView().controlSize(.small).frame(maxWidth:.infinity,maxHeight:.infinity)
      } else {
        HStack {
          VStack(alignment:.leading,spacing:4) {
            Text(verbatim:(m.workspace as NSString).lastPathComponent).font(.headline)
              .lineLimit(1).truncationMode(.middle).help(m.workspace)
            Text(verbatim:m.remote?.destination ?? "この Mac").font(.caption)
              .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
          }
          Spacer(minLength:0)
          if let host = m.remote?.destination, connections.recovery[host] != nil {
            Button { showingFiles = false } label: {
              Image(systemName:"network.slash").foregroundStyle(.red)
            }.buttonStyle(.plain).help("マシンの接続状態を確認")
          }
        }.padding(.horizontal,5)
        Divider()
        if m.reading.tab == .diff && m.features.contains("observe") {
          changesPanel
        } else {
        ScrollViewReader { proxy in
          ScrollView {
            fileRows(compact:compact)
          }.onChange(of:m.reading.path,initial:true) { _,path in
            guard !path.isEmpty else { return }
            DispatchQueue.main.async { proxy.scrollTo(path,anchor:.center) }
          }
        }
        }
      }
    }
  }
  func projectsPanel(compact: Bool) -> some View {
    ZStack(alignment:.topLeading) {
      if showingFiles {
        filesPanel(compact:compact)
          .transition(reduceMotion ? .identity : .move(edge:.trailing))
      } else {
        workspacePanel(compact:compact)
          .transition(reduceMotion ? .identity : .move(edge:.leading))
      }
    }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
      .clipped()
      .animation(reduceMotion ? nil : .easeInOut(duration:0.24),value:showingFiles)
      .padding(10).frame(width:232)
      .background(SidebarSwipe { forward in
        guard !m.switching, !m.authenticating else { return }
        if !forward || !m.workspace.isEmpty { showingFiles = forward }
      })
      .background(Color(nsColor:.windowBackgroundColor),in:RoundedRectangle(cornerRadius:16))
      .clipShape(RoundedRectangle(cornerRadius:16))
      .transition(.move(edge:.leading).combined(with:.opacity))
  }
}
