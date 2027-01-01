import SwiftUI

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
