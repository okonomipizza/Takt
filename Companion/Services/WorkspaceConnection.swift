import SwiftUI

extension Model {
  func markDisconnected() {
    pendingSpace = nil
    pending.removeAll()
    requests.removeAll()
    loadingDelay?.cancel()
    loadingPath = nil
    disconnected = true
    peek = nil; closeLookup(); manualSelection = false
    reading.share = false
  }
  func switchProject(_ root: String, binding: Bool = false) {
    if !binding { pendingSpace = nil }
    guard !switching, !authenticating, !local || root != workspace || disconnected else { return }
    guard FileManager.default.isReadableFile(atPath: root) else {
      pendingSpace = nil
      status = "フォルダを開けません"
      return
    }
    if local, let exe = process.executableURL?.path, let sock = process.arguments?.last {
      replaceConnection([exe, "viewer", root, sock], nil)
    } else {
      replaceConnection(nil, nil, root)
    }
  }
  func connect(_ project: SSHProject, binding: Bool = false) {
    if !binding { pendingSpace = nil }
    guard project.valid, !switching, !authenticating, project != remote || disconnected else { pendingSpace = nil; return }
    transition = .authenticating
    status = "SSH 接続中 · 必要ならセキュリティキーにタッチ"
    Task {
      do {
        let socket = try await SSHConnections.shared.socket(for: project)
        replaceConnection(project.multiplexed(socket), project)
      } catch {
        transition = .idle
        pendingSpace = nil
        status = error.localizedDescription
      }
    }
  }
  private func replaceConnection(_ args: [String]?, _ target: SSHProject?, _ folder: String = "") {
    guard save() else {
      pendingSpace = nil
      transition = .idle
      return
    }
    pending.removeAll()
    invalidateRequests()
    features.removeAll()
    transition = .switching
    reading.share = false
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
      clearSession()
      workspace = ""
      sessions = []
      expanded = []
      directories = [:]
      status = target == nil ? "接続中" : "SSH 接続中 · 必要ならセキュリティキーにタッチ"
      if let args { start(args) } else { openFolder(folder) }
      transition = .idle
    }
  }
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
          markDisconnected()
          if local {
            status = "切断 · プロジェクトを再選択"
          } else if !status.contains("確認してください") && !status.contains("必要です") {
            status = "SSH 切断 · 接続先、認証、サーバー、パスを確認"
          }
        } catch {
          guard source === process, !switching else { return }
          markDisconnected()
          status = error.localizedDescription
        }
      }
    } catch {
      markDisconnected()
      status = error.localizedDescription
    }
  }
}
