import AppKit
import SwiftUI

typealias LocalState<T> = SwiftUI.State<T>

extension Color {
  static let mintInk = Color.mint
  static let roseInk = Color.pink
}
typealias Dict = [String: Any]
struct FileItem: Decodable {
  let name: String
  let file: Bool
}
struct Packet: Decodable, Sendable {
  struct Args: Decodable, Sendable {
    var path, diagram, parent, expected: String?
    var line, end: Int?
  }
  var thread, action, text, error, ready, version: String?
  var ack: String?
  var args: Args?
  var versions: [String: String]?
  var files: [FileItem]?
}
struct SSHProject: Codable, Hashable {
  let destination: String
  let root: String
  init(destination: String, root: String) {
    self.destination = destination
    self.root =
      root.hasPrefix("/")
      ? "/" + root.split(separator: "/").filter { $0 != "." }.joined(separator: "/") : root
  }
  var valid: Bool {
    destination.wholeMatch(of: /([A-Za-z0-9_][A-Za-z0-9_.-]*@)?[A-Za-z0-9][A-Za-z0-9_.-]*/) != nil
      && root.hasPrefix("/") && !root.split(separator: "/").contains("..") && !root.contains("\n")
      && !root.contains("\r") && !root.contains("\0")
  }
  var command: [String] {
    let quoted = "'" + root.replacingOccurrences(of: "'", with: "'\\''") + "'"
    return [
      "/usr/bin/ssh", "-T", "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=yes", "-o",
      "ConnectTimeout=10", "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=2",
      destination, ".local/bin/takt-reader", "viewer", quoted, ".local/state/takt-reader/view.sock",
    ]
  }
}
extension SSHProject {
  // Paths travel as data on stdin, never as shell expressions.
  static let browseScript = #"""
  while IFS= read -r path; do
    case "$path" in
      CREATE:*)
        name=${path#CREATE:}
        case "$name" in
          ""|"."|".."|*/*) printf 'CREATE_ERROR\000\000'; continue ;;
        esac
        if mkdir "./$name" 2>/dev/null; then
          printf 'CREATED\000\000'
        else
          printf 'CREATE_ERROR\000\000'
        fi
        continue ;;
    esac
    if [ -z "$path" ]; then path="$HOME"; fi
    if [ -r "$path" ] && [ -x "$path" ] && cd -P "$path" 2>/dev/null; then
      printf '%s\000' "$PWD"
      for d in ./* ./.[!.]* ./..?*; do
        [ -d "$d" ] && printf '%s\000' "${d#./}"
      done
    else
      printf 'ERROR\000'
    fi
    printf '\000'
  done
  """#
  var browseArgs: [String] {
    Array(command.dropLast(4).dropFirst()) + ["sh -c '" + Self.browseScript.replacingOccurrences(of:"'",with:"'\\''") + "'"]
  }
}
// One foreground OpenSSH master per destination. Closing stdin ends the
// remote cat even if Reader exits without running its termination handler.
@MainActor final class SSHConnections: ObservableObject {
  enum Recovery: Equatable { case retrying, paused }
  @Published private(set) var recovery: [String:Recovery] = [:]
  @Published private(set) var online: [String:String] = [:]
  private var retries: [String:Task<Void,Never>] = [:]
  private var generations: [String:UUID] = [:]

  func maintain(_ projects: [SSHProject]) {
    for host in Set(projects.filter { $0.valid }.map(\.destination)) {
      guard recovery[host] == nil, online[host] == nil else { continue }
      retry(host, immediately:true)
    }
  }

  func lost(_ host: String, socket: String) {
    guard online[host] == socket else { return }
    online[host] = nil
    _ = unlink(socket)
    if links[host]?.socket == socket {
      links.removeValue(forKey:host)?.close()
    }
    retry(host)
  }

  func pause(_ host: String) {
    guard recovery[host] == .retrying || online[host] != nil else { return }
    online[host] = nil
    recovery[host] = .paused
    generations[host] = nil
    retries.removeValue(forKey:host)?.cancel()
    if let link = links.removeValue(forKey:host) {
      link.close()
      _ = unlink(link.socket)
    }
  }

  func retry(_ host: String, immediately: Bool = false) {
    let target = SSHProject(destination:host,root:"/")
    guard target.valid, online[host] == nil, retries[host] == nil else { return }
    recovery[host] = .retrying
    let generation = UUID()
    generations[host] = generation
    retries[host] = Task { [weak self] in
      var delay = immediately ? 0 : 2
      while !Task.isCancelled {
        do { try await Task.sleep(for:.seconds(delay)) } catch { return }
        guard let self, self.generations[host] == generation else { return }
        do {
          _ = try await self.socket(for:target,automatic:true)
          return
        } catch {
          delay = min(60,max(2,delay*2))
        }
      }
    }
  }

  private func ready(_ host:String, socket:String) {
    if online[host] != socket { online[host] = socket }
    if recovery[host] != nil {
      recovery[host] = nil
      retries[host] = nil
      generations[host] = nil
    }
  }

  static let shared = SSHConnections()
  private let executable: String
  init(executable:String = "/usr/bin/ssh") { self.executable = executable }
  private struct Link {
    let process: Process
    let input: Pipe
    let socket: String
    func close() {
      try? input.fileHandleForWriting.close()
      if process.isRunning { process.terminate() }
    }
  }
  private var links: [String: Link] = [:]
  private let directory = "/tmp/takt-" + UUID().uuidString
  func socket(for target: SSHProject, automatic: Bool = false) async throws -> String {
    guard target.valid else { throw Failure("接続先を確認してください") }
    let host = target.destination
    if !automatic && recovery[host] != nil { throw Failure("マシン名の左で再接続を操作してください") }
    if links[host]?.process.isRunning != true {
      if links.isEmpty && !FileManager.default.fileExists(atPath:directory) {
        try FileManager.default.createDirectory(atPath:directory,withIntermediateDirectories:false,
          attributes:[.posixPermissions:0o700])
      }
      let socket = directory + "/" + UUID().uuidString
      let p = Process(), input = Pipe()
      p.executableURL = URL(fileURLWithPath:executable)
      p.arguments = ["-M","-S",socket,"-o","ControlPersist=no"] +
        Array(target.command.dropFirst().dropLast(4)) + ["cat >/dev/null"]
      p.standardInput = input
      p.standardOutput = FileHandle.nullDevice
      p.standardError = FileHandle.nullDevice
      p.terminationHandler = { [weak self] _ in
        Task { @MainActor in self?.lost(host,socket:socket) }
      }
      try p.run()
      links[host] = Link(process:p,input:input,socket:socket)
    }
    guard let link = links[host] else { throw Failure("SSH 接続を開始できません") }
    do {
      for _ in 0..<600 {
        try Task.checkCancellation()
        guard link.process.isRunning else { throw Failure("SSH 接続失敗 · ホスト名・鍵認証・接続状態を確認してください") }
        if FileManager.default.fileExists(atPath:link.socket) {
          guard links[host]?.process === link.process else { throw CancellationError() }
          ready(host,socket:link.socket)
          return link.socket
        }
        try await Task.sleep(for:.milliseconds(100))
      }
      throw Failure("SSH 認証がタイムアウトしました")
    } catch {
      if links[host]?.process === link.process {
        links.removeValue(forKey:host)?.close()
      }
      throw error
    }
  }
  func closeAll() {
    for task in retries.values { task.cancel() }
    retries.removeAll()
    generations.removeAll()
    online.removeAll()
    recovery.removeAll()
    for link in links.values { link.close() }
    for link in links.values { _ = unlink(link.socket) }
    links.removeAll()
    _ = rmdir(directory)
  }
}
extension SSHProject {
  func multiplexed(_ socket:String) -> [String] {
    ["/usr/bin/ssh","-S",socket,"-o","ProxyCommand=false","-o","ControlMaster=no","-o","ControlPersist=no"] + command.dropFirst()
  }
}
struct SSHSheet: Identifiable {
  let id = UUID()
  let host: String
  var space: Model.EmptyWorkspace? = nil
}

@MainActor final class FolderBrowser: ObservableObject {
  @Published var path = ""
  @Published var folders: [String] = []
  @Published var busy = false
  @Published var error = ""
  @Published var host = ""
  private var process: Process?
  private var input: FileHandle?
  private var creation: (() -> Void)?
  private var connecting: Task<Void,Never>?
  private var reader: Task<Void,Never>?
  private var timeout: Task<Void,Never>?
  private var listingOutput: FileHandle?
  func connect(_ target: SSHProject) {
    guard target.valid else { return }
    stop()
    host = target.destination
    busy = true
    connecting = Task { [weak self] in
      do {
        let socket = try await SSHConnections.shared.socket(for:target)
        guard !Task.isCancelled else { return }
        self?.connecting = nil
        self?.start(target,socket:socket)
      } catch {
        guard !Task.isCancelled else { return }
        self?.stop()
        self?.error = error.localizedDescription
      }
    }
  }
  func stop() {
    creation = nil
    connecting?.cancel()
    connecting = nil
    timeout?.cancel()
    listingOutput?.readabilityHandler = nil
    listingOutput = nil
    reader?.cancel()
    reader = nil
    try? input?.close()
    input = nil
    if let process, process.isRunning { process.terminate() }
    process = nil
    busy = false
    host = ""
    path = ""
    folders = []
    error = ""
  }
  func start(_ target: SSHProject, executable: String = "/usr/bin/ssh", initial: String = "", socket: String? = nil) {
    guard target.valid else { return }
    stop()
    let p = Process(), output = Pipe(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: executable)
    p.arguments = executable == "/bin/sh" ? ["-c",target.browseArgs.last!] : target.browseArgs
    if let socket {
      p.arguments = Array(target.multiplexed(socket).dropFirst().dropLast(4)) + target.browseArgs.suffix(1)
    }
    p.standardInput = pipe
    p.standardOutput = output
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { self.error = "接続を開始できませんでした"; return }
    process = p
    host = target.destination
    input = pipe.fileHandleForWriting
    // FileHandle.bytes may queue behind the idle viewer's pending line read.
    let (chunks, sink) = AsyncStream<Data>.makeStream()
    listingOutput = output.fileHandleForReading
    listingOutput?.readabilityHandler = { handle in
      let chunk = handle.availableData
      if chunk.isEmpty {
        handle.readabilityHandler = nil
        sink.finish()
      } else {
        sink.yield(chunk)
      }
    }
    reader = Task { [weak self] in
      var field = Data(), fields = [String]()
      reading: for await chunk in chunks {
        for byte in chunk {
          if Task.isCancelled { return }
          if byte != 0 {
            field.append(byte)
            if field.count > 65536 { break reading }
          } else if !field.isEmpty {
            if let name = String(data:field,encoding:.utf8) { fields.append(name) }
            field.removeAll(keepingCapacity:true)
          } else {
            guard let self, self.process === p else { return }
            self.timeout?.cancel()
            self.busy = false
            if let finish = self.creation {
              self.creation = nil
              if fields == ["CREATED"] { finish() }
              else { self.error = "作成できません。同名の項目や書き込み権限を確認してください。" }
            } else if let first = fields.first, SSHProject(destination:self.host,root:first).valid {
              self.path = first
              self.folders = fields.dropFirst().filter { !$0.contains("/") && !$0.contains("\n") && !$0.contains("\r") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            } else { self.error = "このフォルダを開けません。アクセス権を確認してください。" }
            fields.removeAll()
          }
        }
      }
      guard let self, self.process === p else { return }
      self.stop()
      self.error = "SSH 接続が終了しました。ホスト名・認証・接続先の sh を確認してください。"
    }
    visit(initial)
  }
  func visit(_ next: String) {
    guard !busy, let input, next.isEmpty || SSHProject(destination:host,root:next).valid else { return }
    send(next,input)
  }
  static func validName(_ name:String) -> Bool {
    !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && name != "." && name != ".."
      && !name.contains("/") && !name.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains)
  }
  func create(_ name:String, completion:@escaping (String)->Void) {
    guard !busy, let input, !path.isEmpty, Self.validName(name) else { return }
    let root = (path == "/" ? "" : path) + "/" + name
    creation = { completion(root) }
    send("CREATE:" + name,input)
  }
  private func send(_ next:String,_ input:FileHandle) {
    busy = true
    error = ""
    timeout?.cancel()
    let initial = path.isEmpty
    timeout = Task { [weak self] in
      do { try await Task.sleep(for:.seconds(initial ? 60 : 20)) } catch { return }
      guard let self, !Task.isCancelled, self.busy else { return }
      self.stop()
      self.error = initial ? "60秒以内にホームの一覧を取得できませんでした。SSH 認証と接続先を確認してください。" : "フォルダの応答が20秒間ありません。再接続してください。"
    }
    do { try input.write(contentsOf:Data((next+"\n").utf8)) }
    catch { stop(); self.error = "接続が切れました" }
  }
}

struct SSHFolderPicker: View {
  @StateObject private var browser = FolderBrowser()
  let knownHost: String
  @LocalState private var destination = ""
  @LocalState private var hidden = false
  @Environment(\.dismiss) private var dismiss
  @LocalState private var create = false
  @LocalState private var name = ""
  let select: (SSHProject) -> Void
  var body: some View {
    let host = knownHost.isEmpty ? destination.trimmingCharacters(in:.whitespacesAndNewlines)
      .replacing(/^ssh[ \t]+/, with: "") : knownHost
    let target = SSHProject(destination:host,root:"/")
    VStack(alignment:.leading,spacing:14) {
      Label("SSH ワークスペース",systemImage:"network").font(.headline)
      if browser.host.isEmpty && knownHost.isEmpty {
        TextField("user@host または SSH の別名",text:$destination)
        Text("接続先のホームからフォルダを選択します。プロジェクトを開くには ~/.local/bin/takt-reader が必要です。").font(.caption).foregroundStyle(.secondary)
      } else {
        HStack {
          Label(host,systemImage:"server.rack").lineLimit(1)
          Spacer()
          if knownHost.isEmpty { Button("接続先を変更") { create = false; name = ""; browser.stop() } }
        }
        if !browser.path.isEmpty {
          HStack {
            Button { browser.visit("") } label: { Image(systemName:"house") }.help("ホーム")
            Button { browser.visit((browser.path as NSString).deletingLastPathComponent) } label: { Image(systemName:"arrow.up") }.disabled(browser.path=="/").help("親フォルダ")
            Text(verbatim:browser.path).lineLimit(1).truncationMode(.middle).help(browser.path)
          }.disabled(browser.busy)
          let names = browser.folders.filter { hidden || !$0.hasPrefix(".") }
          ScrollView {
            LazyVStack(spacing:0) {
              if names.isEmpty { Text("サブフォルダなし").foregroundStyle(.secondary).padding() }
              ForEach(names,id:\.self) { name in
                Button { browser.visit((browser.path == "/" ? "" : browser.path)+"/"+name) } label: {
                  HStack {
                    Image(systemName:"folder").foregroundStyle(Color.accentColor)
                    Text(verbatim:name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
                  }.padding(8).contentShape(Rectangle())
                }.buttonStyle(.plain)
              }
            }
          }.frame(height:240).background(.quaternary,in:RoundedRectangle(cornerRadius:12)).disabled(browser.busy).id(browser.path)
          HStack {
            Button {
              create.toggle()
              browser.error = ""
            } label: {
              Label(create ? "既存のフォルダを使う" : "新規フォルダ…",
                    systemImage:create ? "chevron.left" : "folder.badge.plus")
            }.buttonStyle(.plain).foregroundStyle(.secondary).disabled(browser.busy)
            Spacer()
            Toggle("隠しフォルダを表示",isOn:$hidden)
          }.font(.callout)
          if create {
            TextField("新しいフォルダ名",text:$name).disabled(browser.busy)
          }
        }
        if browser.busy { HStack { ProgressView().controlSize(.small); Text(browser.path.isEmpty ? "接続中 · 必要ならセキュリティキーにタッチ" : "読み込み中…") } }
      }
      if !browser.error.isEmpty { Text(browser.error).foregroundStyle(.red).font(.caption) }
      HStack {
        Spacer()
        Button("キャンセル") { dismiss() }.keyboardShortcut(.cancelAction)
        if browser.host.isEmpty {
          Button(knownHost.isEmpty ? "接続" : "再接続") { browser.connect(target) }.disabled(!target.valid).keyboardShortcut(.defaultAction)
        } else {
          if create {
            Button("ここに作成して開く") {
              browser.create(name) { root in
                let project = SSHProject(destination:host,root:root)
                browser.stop()
                dismiss()
                select(project)
              }
            }.disabled(browser.busy || browser.path.isEmpty || !FolderBrowser.validName(name)).keyboardShortcut(.defaultAction)
          } else { Button("このフォルダを開く") {
            let project = SSHProject(destination:browser.host,root:browser.path)
            browser.stop()
            dismiss()
            select(project)
          }.disabled(browser.busy || browser.path.isEmpty).keyboardShortcut(.defaultAction) }
        }
      }
    }.padding(20).frame(width:440).onAppear { if !knownHost.isEmpty { browser.connect(target) } }.onDisappear { browser.stop() }
  }
}

@MainActor final class Model: ObservableObject {
  struct EmptyWorkspace: Identifiable, Codable, Equatable {
    let id: UUID
    let host: String
    let number: Int
    var name: String { "ワークスペース " + String(number) }
  }
  @Published var emptySpaces: [EmptyWorkspace] = [] {
    didSet {
      if let data = try? JSONEncoder().encode(emptySpaces) {
        defaults?.set(data,forKey:"readerEmptySpaces")
      }
    }
  }
  var pendingSpace: (id:UUID, host:String, path:String)?
  var savedMachines: [SSHProject] {
    remotes + emptySpaces.filter { !$0.host.isEmpty }.map { SSHProject(destination:$0.host,root:"/") }
  }
  func addEmpty(_ host:String) {
    let numbers = Set(emptySpaces.filter { $0.host == host }.map(\.number))
    var n = 1
    while numbers.contains(n) { n += 1 }
    emptySpaces.insert(EmptyWorkspace(id:UUID(),host:host,number:n),at:0)
  }
  func bind(_ space:EmptyWorkspace, to root:String) {
    pendingSpace = (space.id,space.host,root)
    if !disconnected && workspace == root && (space.host.isEmpty ? local : remote?.destination == space.host) {
      completeBinding(space.host,root)
    } else if space.host.isEmpty {
      switchProject(root)
    } else {
      connect(SSHProject(destination:space.host,root:root))
    }
  }
  func completeBinding(_ host:String,_ root:String) {
    guard let pendingSpace, pendingSpace.host == host, pendingSpace.path == root else { return }
    emptySpaces.removeAll { $0.id == pendingSpace.id && $0.host == host }
    self.pendingSpace = nil
  }
  @Published var status = "接続中"
  @Published var thread = ""
  struct Session: Identifiable {
    let id: String
    let title: String
    var label: String { title + " · " + String(id.suffix(8)) }
  }
  @Published var sessions: [Session] = []
  func refreshSessions() throws {
    guard let db else { return }
    let prefix = worktree.uuidString
    try db.run(
      "CREATE TABLE IF NOT EXISTS reader_sessions(scope TEXT PRIMARY KEY,title TEXT NOT NULL)")
    let rows = try db.run(
      """
      SELECT substr(v.scope,37),coalesce(s.title,''),v.path,v.tab
      FROM views v LEFT JOIN reader_sessions s ON s.scope=v.scope
      WHERE substr(v.scope,1,36)=? AND v.scope<>? ORDER BY v.rowid DESC
      """, [prefix, prefix + "local-browser"])
    sessions = rows.map { row in
      let file = (row[2] as NSString).lastPathComponent
      let fallback = file.isEmpty ? "Codex" : (row[3] == "2" ? "Diff · " : "") + file
      return Session(id: row[0], title: row[1].isEmpty ? fallback : row[1])
    }
  }
  func selectSession(_ id: String) {
    guard id != thread, sessions.contains(where: { $0.id == id }) else { return }
    do {
      try activate(id)
      try restoreSession()
      status = "接続済み"
    } catch { status = error.localizedDescription }
  }
  @Published var path = ""
  @Published var text = ""
  @Published var version = ""
  @Published var tab = 1
  @Published var share = false
  @Published var wide = false
  @Published var directories: [String: [FileItem]] = [:]
  @Published var expanded = Set<String>()
  @Published var remote: SSHProject?
  @Published var remotes: [SSHProject] = []
  @Published var disconnected = false
  @Published var projects: [String] = []
  @Published var switching = false
  @Published var authenticating = false
  var local: Bool { process.executableURL?.lastPathComponent != "ssh" }
  var defaults: UserDefaults? {
    ProcessInfo.processInfo.environment["TAKT_TEST_HOME"] == nil ? .standard : nil
  }
  struct Row: Identifiable {
    let id: String
    let name: String
    let file: Bool
    let level: Int
  }
  var rows: [Row] {
    var result = [Row]()
    func walk(_ parent: String, _ level: Int) {
      for f in directories[parent] ?? [] {
        let path = parent.isEmpty ? f.name : parent + "/" + f.name
        result.append(Row(id: path, name: f.name, file: f.file, level: level))
        if !f.file && expanded.contains(path) { walk(path, level + 1) }
      }
    }
    walk("", 0)
    return result
  }
  func revealPath() {
    var parent = ""
    for component in path.split(separator: "/").dropLast() {
      parent = parent.isEmpty ? String(component) : parent + "/" + component
      expanded.insert(parent)
      if directories[parent] == nil { request("list", ["path": parent]) }
    }
  }
  func switchProject(_ root: String) {
    guard !switching, !authenticating, !local || root != workspace || disconnected else { return }
    guard FileManager.default.isReadableFile(atPath: root) else {
      status = "フォルダを開けません"
      return
    }
    if local, let exe = process.executableURL?.path, let sock = process.arguments?.last {
      replaceConnection([exe, "viewer", root, sock], nil)
    } else {
      replaceConnection(nil, nil, root)
    }
  }
  func connect(_ project: SSHProject) {
    guard project.valid, !switching, !authenticating, project != remote || disconnected else { return }
    authenticating = true
    status = "SSH 接続中 · 必要ならセキュリティキーにタッチ"
    Task {
      do {
        let socket = try await SSHConnections.shared.socket(for: project)
        authenticating = false
        replaceConnection(project.multiplexed(socket), project)
      } catch {
        authenticating = false
        status = error.localizedDescription
      }
    }
  }
  private func replaceConnection(_ args: [String]?, _ target: SSHProject?, _ folder: String = "") {
    switching = true
    save()
    share = false
    try? input.fileHandleForWriting.close()
    Task {
      for _ in 0..<35 {
        if !process.isRunning { break }
        try? await Task.sleep(for: .milliseconds(60))
      }
      if process.isRunning { process.terminate() }
      remote = target
      disconnected = false
      process = Process()
      input = Pipe()
      output = Pipe()
      thread = ""
      workspace = ""
      store = nil
      page = nil
      entries = []
      current = nil
      tab = 1
      path = ""
      text = ""
      selection = nil
      version = ""
      lastPath = ""
      snippet = ""
      expanded = []
      directories = [:]
      sessions = []
      status = target == nil ? "接続中" : "SSH 接続中 · 必要ならセキュリティキーにタッチ"
      if let args { start(args) } else { openFolder(folder) }
      switching = false
    }
  }
  @Published var selection: TextSelection?
  @Published var entries = [CompanionDiagrams.Entry]()
  @Published var current: UUID?
  @Published var page: CompanionDiagrams.Snapshot?
  @Published var camera = CompanionDiagrams.Camera()
  var input = Pipe(), output = Pipe(), process = Process()
  var store: CompanionDiagrams?, db: Connection?, workspace = "", lastPath = ""
  @Published var snippet = ""
  @Published var snippetPath = ""
  var host = UUID(), worktree = UUID()
  func choose(space:EmptyWorkspace? = nil, onSelect: () -> Void = {}) {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.prompt = "ワークスペースとして開く"
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = false
    guard panel.runModal() == .OK, let root = panel.url?.resolvingSymlinksInPath().path else { return }
    if let space { bind(space,to:root) } else { switchProject(root) }
    onSelect()
  }
  func openFolder(_ root: String) {
    let server = Bundle.main.bundleURL.appendingPathComponent(
      "Contents/MacOS/takt-companion-server"
    ).path
    let socket = URL.applicationSupportDirectory.appendingPathComponent("TaktReader/ipc/view.sock")
      .path
    let args = [server, "viewer", root, socket]
    start(args)
  }
  func start(_ custom: [String]? = nil) {
    guard process.executableURL == nil else { return }
    if custom == nil {
      if let data = defaults?.data(forKey:"readerEmptySpaces"),
         let spaces = try? JSONDecoder().decode([EmptyWorkspace].self,from:data) {
        emptySpaces = spaces.filter { $0.host.isEmpty || SSHProject(destination:$0.host,root:"/").valid }
      }
      if let data = defaults?.data(forKey: "readerSSHProjects"),
        let saved = try? JSONDecoder().decode([SSHProject].self, from: data)
      {
        remotes = saved.filter { $0.valid }
      }
      projects = defaults?.stringArray(forKey: "readerProjects") ?? []
    }
    if custom == nil, CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--folder" {
      openFolder(CommandLine.arguments[2])
      return
    }
    if custom == nil, CommandLine.arguments.count == 1,
      let saved = defaults?.stringArray(forKey: "readerProjects")
    {
      projects = saved
      if let root = saved.first, FileManager.default.isReadableFile(atPath: root) {
        openFolder(root)
        return
      }
    }
    let args = custom ?? Array(CommandLine.arguments.dropFirst())
    guard args.count >= 4 else {
      status = "ワークスペースを選択してください"
      return
    }
    process.executableURL = URL(fileURLWithPath: args[0])
    process.arguments = Array(args.dropFirst())
    process.standardInput = input
    process.standardOutput = output
    let diagnostic = Pipe()
    if !local {
      process.standardError = diagnostic
      diagnostic.fileHandleForReading.readabilityHandler = { [weak self, weak diagnostic] handle in
        let data = handle.availableData
        if data.isEmpty {
          handle.readabilityHandler = nil
          return
        }
        let msg = String(decoding: data, as: UTF8.self)
        let tip: String
        if msg.contains("private socket directory required") {
          tip = "接続先の ~/.local/state/takt-reader の権限を確認してください"
        } else if msg.contains("viewer already running") {
          tip = "接続先で起動中の Reader を確認してください"
        } else if msg.contains("Confirm user presence") {
          tip = "セキュリティキーにタッチしてください"
        } else if msg.contains("Permission denied") {
          tip = "SSH 認証または実行権限を確認してください"
        } else if msg.contains("Host key verification failed") {
          tip = "SSH ホスト鍵を確認してください"
        } else if msg.contains("takt-reader")
          && (msg.contains("not found") || msg.contains("No such file")
            || msg.contains("Unknown command"))
        {
          tip = "接続先に ~/.local/bin/takt-reader が必要です"
        } else {
          return
        }
        Task { @MainActor [weak self, weak diagnostic] in
          guard let self, let diagnostic, self.process.standardError as? Pipe === diagnostic else { return }
          self.status = tip
        }
      }
    }
    do {
      let dir =
        ProcessInfo.processInfo.environment["TAKT_TEST_HOME"].map { URL(fileURLWithPath: $0) }
        ?? URL.applicationSupportDirectory.appendingPathComponent("TaktReader")
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      db = try Connection(dir.appendingPathComponent("reader.sqlite"))
      try db?.run("PRAGMA foreign_keys=ON")
      try db?.run("CREATE TABLE IF NOT EXISTS ids(name TEXT PRIMARY KEY,id TEXT)")
      try db?.run(
        "CREATE TABLE IF NOT EXISTS views(scope TEXT PRIMARY KEY,path TEXT,tab TEXT,line TEXT)")
      try process.run()
      try output.fileHandleForWriting.close()
      let source = process
      let handle = output.fileHandleForReading
      Task {
        do {
          for try await line in handle.bytes.lines {
            guard source === process, !switching else { return }
            do { try accept(JSONDecoder().decode(Packet.self, from: Data(line.utf8))) } catch {
              status = error.localizedDescription
            }
          }
          guard source === process, !switching else { return }
          disconnected = true
          if local {
            status = "切断 · プロジェクトを再選択"
          } else if !status.contains("確認してください") && !status.contains("必要です") {
            status = "SSH 切断 · 接続先、認証、サーバー、パスを確認"
          }
          share = false
        } catch {
          guard source === process, !switching else { return }
          disconnected = true
          status = error.localizedDescription
          share = false
        }
      }
    } catch {
      disconnected = true
      status = error.localizedDescription
    }
  }
  func key(_ name: String) throws -> UUID {
    try db?.run("INSERT OR IGNORE INTO ids VALUES(?,?)", [name, UUID().uuidString])
    guard let row = try db?.run("SELECT id FROM ids WHERE name=?", [name]).first,
      let id = UUID(uuidString: row[0])
    else { throw Failure("DB error") }
    return id
  }
  func send(_ data: Dict) {
    guard process.isRunning, let bytes = try? JSONSerialization.data(withJSONObject: data) else {
      return
    }
    try? input.fileHandleForWriting.write(contentsOf: bytes + Data([10]))
  }
  func request(_ action: String, _ args: Dict) {
    send(["thread": thread.isEmpty ? "local-browser" : thread, "action": action, "args": args])
  }
  var scope: String { worktree.uuidString + thread }
  var range: [Int]? {
    guard case .selection(let r) = selection?.indices, !r.isEmpty else { return nil }
    let idx = LineIndex(text)
    let ns = NSRange(r, in: text)
    return [idx.line(at: ns.location) + 1, idx.line(at: NSMaxRange(ns) - 1) + 1]
  }
  func save() {
    guard !thread.isEmpty else { return }
    _ = try? db?.run(
      "INSERT OR REPLACE INTO views VALUES(?,?,?,?)",
      [scope, path, String(tab), String(range?.first ?? 1)])
    if let current { try? store?.save(camera, for: current) }
    if thread != "local-browser" {
      if let title = page?.diagram.title, tab == 0 {
        _ = try? db?.run("INSERT OR REPLACE INTO reader_sessions VALUES(?,?)", [scope, title])
      }
      try? refreshSessions()
    }
  }
  func load(_ id: UUID?) throws {
    guard let store else { return }
    if let id { try store.select(id) }
    entries = try store.entries()
    current = try store.current()
    page = try current.map { try store.snapshot($0) }
    camera = page?.camera ?? .init()
    snippet = ""
  }
  private func activate(_ id: String) throws {
    save()
    share = false
    selection = nil
    path = ""
    text = ""
    version = ""
    thread = id
    tab = 1
    wide = false
    snippet = ""
    current = nil
    entries = []
    page = nil
    lastPath = ""
    store = try CompanionDiagrams(
      db: db!, scope: .init(host: host, worktree: worktree, thread: id))
    try load(nil)
  }
  private func restoreSession() throws {
    if let r = try db?.run("SELECT path,tab,line FROM views WHERE scope=?", [scope]).first {
      tab = Int(r[1]) ?? 1
      path = r[0]
      if tab != 0 && !r[0].isEmpty {
        request(tab == 2 ? "show_diff" : "show_code", ["path": r[0], "line": Int(r[2]) ?? 1])
      }
    } else {
      if page != nil { tab = 0 }
      save()
    }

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
      if let e = p.error { throw Failure(e) }
      guard let id = p.thread, !id.isEmpty, let action = p.action else {
        throw Failure("会話を特定できません")
      }
      let switched = id != thread
      if switched {
        guard p.ack != nil || (thread.isEmpty && id == "local-browser"),
          !["get_selection", "get_view_state", "resolve_symbol"].contains(action)
        else { throw Failure("対象の会話が開かれていません") }
        try activate(id)
      }
      let a = p.args
      switch action {
      case "open_view":
        if !switched { break }
        try restoreSession()

      case "show_code", "show_diff":
        if let expected = a?.expected, expected != p.version { throw Failure("図の作成時からファイルが変わりました") }
        if a?.expected != nil {
          let rows = (p.text ?? "").components(separatedBy: "\n")
          let start = a?.line ?? 1
          let end = a?.end ?? start
          guard start > 0, end >= start, end <= rows.count else { throw Failure("行範囲が無効です") }
          snippetPath = a?.path ?? ""
          snippet = rows[(start - 1)...(end - 1)].joined(separator: "\n")
          break
        }
        let body = p.text ?? ""
        let lo = a?.line ?? 1
        let hi = a?.end ?? lo
        var next: TextSelection?
        if action == "show_code" && !body.isEmpty {
          guard lo > 0, hi >= lo, let ns = LineIndex(body).selection(lo - 1, hi - 1),
            let r = Range(ns, in: body)
          else { throw Failure("行範囲が無効です") }
          next = TextSelection(range: r)
        }
        if path != a?.path { lastPath = path }
        selection = nil
        text = body
        selection = next
        path = a?.path ?? ""
        revealPath()
        version = p.version ?? ""
        tab = action == "show_code" ? 1 : 2
        share = false
        if tab == 1 { wide = false }
        save()
      case "show_diagram":
        guard let raw = a?.diagram, let store else { throw Failure("図解がありません") }
        let parent = a?.parent.flatMap(UUID.init(uuidString:))
        guard a?.parent == nil || parent != nil else { throw Failure("親IDが無効です") }
        save()
        guard let artifact = Artifact.decode(raw),
          artifact.content.nodes.allSatisfy({ $0.excerpt == nil })
        else { throw Failure("図解にはコード本文を含めないでください") }
        let new = try store.append(raw, revisions: p.versions ?? [:], parent: parent)
        try load(new)
        tab = 0
        wide = false
        share = false
        save()
      case "get_selection":
        guard share, tab == 1, let range else { throw Failure("コードを選択し、共有をオンにしてください") }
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
      result["path"] = path
      result["version"] = version
      result["tab"] = tab
      result["diagramId"] = current?.uuidString
      result["count"] = entries.count
    } catch {
      result["error"] = error.localizedDescription
      status = error.localizedDescription
    }
  }
}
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

struct BranchQuery: Hashable, Sendable {
  let root: String
  let remote: SSHProject?
  let socket: String?
  // Keep workspace paths out of shell syntax, including on fish hosts.
  static let script = """
  IFS= read -r dir || exit 1
  cd "$dir" || exit 1
  git symbolic-ref --quiet --short HEAD || {
    rev=$(git rev-parse --verify --short HEAD) || exit 1
    echo "HEAD · $rev"
  }
  """
  func read() async -> String? {
    guard root.hasPrefix("/"), !root.contains("\n") else { return nil }
    let p = Process(), input = Pipe(), output = Pipe()
    if let remote {
      guard let socket, remote.valid, remote.root == root else { return nil }
      p.executableURL = URL(fileURLWithPath:"/usr/bin/ssh")
      p.arguments = Array(remote.multiplexed(socket).dropFirst().dropLast(4)) + ["sh -c '" + Self.script + "'"]
    } else {
      p.executableURL = URL(fileURLWithPath:"/bin/sh")
      p.arguments = ["-c",Self.script]
    }
    p.standardInput = input
    p.standardOutput = output
    p.standardError = FileHandle.nullDevice
    do {
      try p.run()
      defer { if p.isRunning { p.terminate() } }
      try input.fileHandleForWriting.write(contentsOf:Data((root+"\n").utf8))
      try input.fileHandleForWriting.close()
      for _ in 0..<100 {
        if !p.isRunning { break }
        try await Task.sleep(for:.milliseconds(50))
      }
      guard !p.isRunning, p.terminationStatus == 0,
            let data = try output.fileHandleForReading.readToEnd(),
            let result = String(data:data,encoding:.utf8)?.trimmingCharacters(in:.newlines),
            !result.isEmpty, !result.contains("\n") else { return nil }
      return result
    } catch { return nil }
  }
}

struct WorkspaceLocation: View {
  let query: BranchQuery?
  let path: String
  @LocalState private var branch: String?
  @LocalState private var refresh = 0
  var body: some View {
    VStack(alignment:.trailing,spacing:2) {
      if let branch {
        HStack(spacing:4) {
          Image(systemName:"arrow.triangle.branch")
          Text(verbatim:branch).truncationMode(.middle)
        }.font(.caption.weight(.medium)).foregroundStyle(.secondary).help(branch)
      }
      Text(verbatim:path).truncationMode(.middle).help(path)
    }.lineLimit(1)
      .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in refresh += 1 }
      .task(id:Key(query:query,refresh:refresh)) {
        guard let query else { branch = nil; return }
        repeat {
          let value = await query.read()
          guard !Task.isCancelled else { return }
          branch = value
          do { try await Task.sleep(for:.seconds(10)) } catch { return }
        } while !Task.isCancelled
      }
  }
  private struct Key: Equatable { let query:BranchQuery?; let refresh:Int }
}

struct Reader: View {
  private var branchQuery: BranchQuery? {
    guard !m.workspace.isEmpty, !m.disconnected, !m.switching else { return nil }
    if let project = m.remote {
      guard let socket = connections.online[project.destination] else { return nil }
      return BranchQuery(root:m.workspace,remote:project,socket:socket)
    }
    guard m.local else { return nil }
    return BranchQuery(root:m.workspace,remote:nil,socket:nil)
  }
  @ObservedObject private var connections = SSHConnections.shared
  private func restoreRemote() {
    guard let target = m.remote, m.disconnected, !m.switching, !m.authenticating,
      let socket = connections.online[target.destination],
      m.process.arguments?.dropFirst().first != socket else { return }
    m.connect(target)
  }
  @ViewBuilder private func reconnectButton(_ project: SSHProject) -> some View {
    if connections.online[project.destination] != nil {
      Button("ワークスペースを開き直す") { m.connect(project) }
    }
  }
  @ObservedObject var m: Model
  @LocalState private var position = ScrollPosition()
  func attempt(_ f: () throws -> Void) {
    do { try f() } catch { m.status = error.localizedDescription }
  }
  func restoreSnippet() {
    guard let page = m.page,
      let node = page.diagram.content.nodes.first(where: { $0.id == m.camera.node }),
      let file = node.file
    else { return }
    m.request(
      "show_code",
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
              m.save()
              try m.load(target)
            }
          },
          bookmark: { target in
            attempt {
              try m.store?.toggleBookmark(target)
              m.save()
              try m.load(nil)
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
            m.snippet=""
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
        if !m.snippet.isEmpty {
          Divider()
          Button(m.snippetPath + " ↗") {
            let node = page.diagram.content.nodes.first { $0.id == m.camera.node }
            m.request(
              "show_code",
              [
                "path": m.snippetPath, "line": node?.line ?? 1,
                "end": node?.endLine ?? node?.line ?? 1,
              ])
          }
          SourceReader(
            text: m.snippet, diff: false, size: NSFont.systemFontSize, accent: .indigo,
            selection: .constant(nil), go: m.snippetPath.hasSuffix(".go")
          ).frame(height: 120).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
      } else {
        ContentUnavailableView("図解を待っています", systemImage: "point.3.connected.trianglepath.dotted")
      }
    }
  }
  func cell(_ line: PatchRow.Line?, _ sign: String, _ color: Color) -> some View {
    Text(line.map { "\($0.number)  " + sign + " " + $0.text } ?? " ").font(
      .system(.body, design: .monospaced)
    ).textSelection(.enabled).padding(4).frame(maxWidth: .infinity, alignment: .leading).background(
      color.opacity(0.15))
  }
  var split: some View {
    let rows = PatchRow.parse(m.text)
    return VStack {
      HStack {
        Text("変更前 · HEAD")
        Spacer()
        Text("変更後 · 作業ツリー")
      }
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(rows.indices, id: \.self) { i in
            let row = rows[i]
            if let h = row.header {
              Text(h).foregroundStyle(.secondary)
            } else {
              HStack(alignment: .top, spacing: 1) {
                cell(row.left, row.changed ? "−" : " ", row.changed ? .red : .clear)
                cell(row.right, row.changed ? "+" : " ", row.changed ? .green : .clear)
              }
            }
          }
        }
      }
    }
  }
  @LocalState private var sidebar = true
  @LocalState private var sshForm: SSHSheet?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @LocalState private var foldedHosts = Set<String>()
  @LocalState private var showingFiles = false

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
                  m.request(m.tab == 2 ? "show_diff" : "show_code", ["path": row.id])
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
                    Color.accentColor.opacity(m.path == row.id ? 0.16 : 0),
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
        ScrollViewReader { proxy in
          ScrollView {
            fileRows(compact:compact)
          }.onChange(of:m.path,initial:true) { _,path in
            guard !path.isEmpty else { return }
            DispatchQueue.main.async { proxy.scrollTo(path,anchor:.center) }
          }
        }
      }
    }
  }
  private func projectsPanel(compact: Bool) -> some View {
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
  private var readingPanel: some View {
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
        } else if m.tab == 0 {
          diagram
        } else if m.wide {
          split
        } else if m.text.isEmpty {
          ContentUnavailableView(
            m.tab == 2 ? "差分なし" : "コードを待っています",
            systemImage: "chevron.left.forwardslash.chevron.right")
        } else {
          SourceReader(
            text: m.text, diff: m.tab == 2, size: NSFont.systemFontSize, accent: .indigo,
            selection: $m.selection, go: m.path.hasSuffix(".go")
          )
          .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
      }

    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .padding(m.tab == 0 || m.wide ? 12 : 5)
      .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
      .clipShape(RoundedRectangle(cornerRadius: 14))
  }
  var body: some View {
    VStack(spacing: 12) {
      HStack {
        if m.process.executableURL == nil { Button("フォルダを選択") { m.choose { showingFiles = true } } }
        if !m.wide {
          Button {
            sidebar.toggle()
          } label: {
            Image(systemName: "sidebar.left").foregroundStyle(
              sidebar ? Color.accentColor : Color.primary)
          }.help("プロジェクトとファイル").accessibilityLabel("プロジェクトとファイル").keyboardShortcut(
            "e", modifiers: [.command, .option])
          ForEach(0..<3) { i in
            Button(["図解", "コード", "Diff"][i]) {
              m.save()
              m.share = false
              if i == 0 {
                m.tab = 0
              } else if m.path.isEmpty {
                m.tab = i
              } else if !m.path.isEmpty {
                m.request(i == 1 ? "show_code" : "show_diff", ["path": m.path])
              }
            }.foregroundStyle(i == m.tab ? Color.indigo : Color.primary)
          }
        }
        Spacer()
        WorkspaceLocation(query:branchQuery,path:m.path.isEmpty ? m.workspace : m.path).id(branchQuery)
        if m.tab == 2 { Button(m.wide ? "元に戻す" : "左右に拡大") { m.wide.toggle() } }
      }
      GeometryReader { geo in
        let compact = geo.size.width < 700
        ZStack(alignment: .leading) {
          HStack(spacing: 10) {
            if sidebar && !compact && !m.wide { projectsPanel(compact: false) }
            readingPanel
          }
          if sidebar && compact && !m.wide {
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
        if let project = m.remote, let state = connections.recovery[project.destination] {
          Text(state == .paused ? "一時停止中" : "SSH 再接続中")
        } else { Text(m.status) }
        Spacer()
        Text((m.workspace as NSString).lastPathComponent).foregroundStyle(.secondary)
        if m.tab == 1 && !m.lastPath.isEmpty {
          Button("戻る") { m.request("show_code", ["path": m.lastPath]) }
        }
        if m.tab == 1 && m.path.hasSuffix(".go") {
          Button("定義へ") {
            if case .selection(let r) = m.selection?.indices, let n = m.range?.first {
              let prefix = m.text[..<r.lowerBound]
              let col =
                prefix.suffix(
                  from: prefix.lastIndex(of: "\n").map { prefix.index(after: $0) }
                    ?? prefix.startIndex
                ).utf8.count + 1
              m.request("resolve_symbol", ["path": m.path, "line": n, "column": col])
            }
          }.disabled(m.range == nil)
        }
        if m.tab == 1 {
          Toggle("選択を共有", isOn: $m.share).toggleStyle(.switch).disabled(m.range == nil && !m.share)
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
        if !Task.isCancelled && m.tab == 0 { m.save() }
      }
      .onChange(of: m.wide) { _, wide in
        if let w = NSApp.windows.first(where: { $0.isVisible }),
          w.styleMask.contains(.fullScreen) != wide
        {
          w.toggleFullScreen(nil)
        }
      }
      .onExitCommand { m.wide = false }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification))
    { _ in m.wide = false }
      .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification))
    { _ in
      m.save()
      try? m.input.fileHandleForWriting.close()
      SSHConnections.shared.closeAll()
    }
      .onDisappear {
        m.save()
        m.share = false
      }
  }
}
@main struct TaktReader: App {
  let model: Model
  init() {
    model = Model()
    model.start()
    SSHConnections.shared.maintain(model.savedMachines)
  }
  var body: some Scene { WindowGroup("Takt") { Reader(m: model) } }
}
