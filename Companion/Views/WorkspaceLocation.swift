import SwiftUI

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
  let branch: String?
  let path: String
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
  }
}
