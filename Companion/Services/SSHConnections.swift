import SwiftUI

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
