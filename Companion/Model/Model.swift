import SwiftUI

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
  func bind(_ space:EmptyWorkspace, to root:String) {
    guard transition == .idle else { return }
    pendingSpace = (space.id,space.host,root)
    if !disconnected && workspace == root && (space.host.isEmpty ? local : remote?.destination == space.host) {
      completeBinding(space.host,root)
    } else if space.host.isEmpty {
      switchProject(root, binding: true)
    } else {
      connect(SSHProject(destination:space.host,root:root), binding: true)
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
  enum Transition { case idle, authenticating, switching }
  @Published var transition: Transition = .idle
  var switching: Bool { transition == .switching }
  var authenticating: Bool { transition == .authenticating }
  @Published var reading = ReadingState()
  @Published var saveWarning: String?
  @Published var snippet: Snippet?
  @Published var peek: Hit?
  @Published var lookup: Lookup?
  @Published var hits = [Hit]()
  @Published var searchNote = ""
  @Published var symbols = [SymbolRow]()
  @Published var previewRange: NSRange?
  @Published var manualSelection = false
  @Published var links: [DiagramLink] = []
  @Published var branch: String?
  @Published var changes: [GitChange] = []
  @Published var gitError: String?
  @Published var ignoreSpaces = false
  @Published var checkedVersions: [String:String] = [:]
  @Published var watchWarning: String?
  var watchCursor = 0
  var scrolling = Set<String>()
  @Published var followMode: FollowMode = .auto
  @Published var pending: [PendingView] = []
  var lastInteraction: ContinuousClock.Instant?
  @Published var trail = Trail()
  var travel: (id:String,target:Visit,forward:Bool?)?
  @Published var navigationNotice: String?
  var features = Set<String>()
  var requests: [String:String] = [:]
  var loadingDelay: Task<Void,Never>?
  @Published var loadingPath: String?
  var snippetID: String?
  @Published var directories: [String: [FileItem]] = [:]
  @Published var expanded = Set<String>()
  @Published var remote: SSHProject?
  @Published var remotes: [SSHProject] = []
  @Published var disconnected = false
  @Published var projects: [String] = []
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
    for component in reading.path.split(separator: "/").dropLast() {
      parent = parent.isEmpty ? String(component) : parent + "/" + component
      expanded.insert(parent)
      if directories[parent] == nil { request("list", ["path": parent]) }
    }
  }
  @Published var entries = [CompanionDiagrams.Entry]()
  @Published var current: UUID?
  @Published var page: CompanionDiagrams.Snapshot?
  @Published var camera = CompanionDiagrams.Camera()
  var input = Pipe(), output = Pipe(), process = Process()
  var store: CompanionDiagrams?, db: Connection?, workspace = ""
  var host = UUID(), worktree = UUID()
}
