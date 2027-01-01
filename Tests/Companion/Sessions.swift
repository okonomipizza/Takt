import SwiftUI
@main struct SessionTest {
  @MainActor static func main() async throws {
    if let host = ProcessInfo.processInfo.environment["TAKT_TEST_SSH_HOST"] {
      let connections = SSHConnections()
      defer { connections.closeAll() }
      var first: String?
      for root in ["/tmp/one","/tmp/two"] {
        let target = SSHProject(destination:host,root:root)
        let socket = try await connections.socket(for:target)
        if let first { precondition(first == socket) }
        first = socket
        let probe = Process()
        probe.executableURL = URL(fileURLWithPath:"/usr/bin/ssh")
        // Forbid direct fallback so success proves the same master served both calls.
        probe.arguments = ["-o","ProxyCommand=false"] + Array(target.multiplexed(socket).dropFirst().dropLast(4)) + ["true"]
        try probe.run()
        probe.waitUntilExit()
        precondition(probe.terminationStatus == 0)
      }
      print("PASS one SSH master / two channels / direct fallback disabled")
      return
    }
    let style = NSMutableParagraphStyle()
    SourceReader.fixLineHeight(style,size:13)
    let sampleLines = "package main\n\n// 日本語\n🙂\nimport"
    let store = NSTextStorage(string:sampleLines,attributes:[.font:NSFont.monospacedSystemFont(ofSize:13,weight:.regular),.paragraphStyle:style])
    let layout = NSLayoutManager()
    let container = NSTextContainer(size:NSSize(width:600,height:500))
    layout.addTextContainer(container)
    store.addLayoutManager(layout)
    layout.ensureLayout(for:container)
    var centers = [CGFloat]()
    layout.enumerateLineFragments(forGlyphRange:NSRange(location:0,length:layout.numberOfGlyphs)) { rect,_,_,_,_ in centers.append(rect.midY) }
    precondition(centers.count == 5 && zip(centers,centers.dropFirst()).allSatisfy { abs($1-$0-21)<0.01 })
    print("PASS fixed row pitch / blank / Japanese / emoji")
    for ext in Set(TreeInk.languages.keys) {
      let code = NSMutableAttributedString(string:"// hello\nconst x = 1;")
      precondition(TreeInk.apply(code,ext:ext,dark:true),ext)
    }
    for dark in [false,true] {
      for (ext,word) in [("swift","let"),("ts","const"),("js","function"),("py","def"),("rs","fn"),("nix","let"),("sh","export"),("json","true"),("yaml","false"),("toml","true"),("sql","SELECT"),("cpp","class")] {
        let sample = NSMutableAttributedString(string:ext == "nix" ? "let x = 123; in x" : word + " Foo(123)")
        SourceInk.apply(sample,path:"file."+ext,dark:dark)
        precondition(sample.attribute(.foregroundColor,at:0,effectiveRange:nil) != nil,ext)
      }
      let zig = NSMutableAttributedString(string:"// 日本語 🔥\nconst std = @import(\"std\");\npub fn read(n: u32) void { _ = n; }")
      precondition(TreeInk.apply(zig,ext:"zig",dark:dark))
      for key in ["//","const","@import","\"std\"","fn","read","u32"] {
        precondition(zig.attribute(.foregroundColor,at:(zig.string as NSString).range(of:key).location,effectiveRange:nil) != nil,key)
      }
      let sample = """
      // 日本語 func
      package main
      import "context"
      func Read(ctx Context) { println(`if`, 42) }
      """
      let result = NSMutableAttributedString(string:sample)
      GoInk.apply(result,dark:dark)
      func color(_ token:String) -> NSColor {
        result.attribute(.foregroundColor, at:(sample as NSString).range(of:token).location, effectiveRange:nil) as! NSColor
      }
      let colors = ["日本語","package","context","Read","Context","42"].map { color($0) }
      precondition(Set(colors).count == 6 && color("func") == color("日本語") && color("if") == color("context") && result.string == sample)
    }
    print("PASS Go colors / dark + light / UTF-16 / literals")
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer {try? FileManager.default.removeItem(at: root)}
    let repo = root.appendingPathComponent("branch test's 日本語")
    try FileManager.default.createDirectory(at:repo,withIntermediateDirectories:false)
    let query = BranchQuery(root:repo.path,remote:nil,socket:nil)
    let missing = await query.read()
    precondition(missing == nil)
    func git(_ args:[String]) throws {
      let p = Process()
      p.executableURL = URL(fileURLWithPath:"/usr/bin/git")
      p.arguments = ["-C",repo.path,"-c","user.name=Fixture","-c","user.email=test@example.invalid","-c","core.hooksPath=/dev/null","-c","commit.gpgsign=false"] + args
      try p.run()
      p.waitUntilExit()
      precondition(p.terminationStatus == 0)
    }
    try git(["init","-q","-b","feature/example"])
    let initialBranch = await query.read()
    precondition(initialBranch == "feature/example")
    try git(["commit","-qm","fixture","--allow-empty"])
    try git(["checkout","-q","--detach"])
    let detached = await query.read()
    precondition(detached?.hasPrefix("HEAD · ") == true)
    print("PASS branch / outside repository / unborn / detached")
    let fakeSSH = root.appendingPathComponent("mock-ssh")
    try """
    #!/bin/sh
    : > "$3"
    exec /bin/cat
    """.write(to:fakeSSH,atomically:true,encoding:.utf8)
    try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:fakeSSH.path)
    let pool = SSHConnections(executable:fakeSSH.path)
    let saved = [SSHProject(destination:"alpha",root:"/one"),
                 SSHProject(destination:"alpha",root:"/other"),
                 SSHProject(destination:"beta",root:"/two")]
    pool.maintain(saved)
    for _ in 0..<100 where pool.online.count != 2 { try await Task.sleep(for:.milliseconds(20)) }
    precondition(pool.online.count == 2)
    let beta = pool.online["beta"]
    pool.pause("beta")
    pool.maintain(saved)
    precondition(pool.recovery["beta"] == .paused && pool.online["beta"] == nil)
    pool.retry("beta",immediately:true)
    for _ in 0..<100 where pool.online["beta"] == nil { try await Task.sleep(for:.milliseconds(20)) }
    precondition(pool.online["beta"] != nil && pool.online["beta"] != beta)
    print("PASS startup / 3 workspaces on 2 hosts / online pause and resume")
    let original = try await pool.socket(for:SSHProject(destination:"alpha",root:"/one"))
    let unaffected = try await pool.socket(for:SSHProject(destination:"beta",root:"/two"))
    pool.lost("alpha",socket:original)
    precondition(pool.recovery["alpha"] == .retrying)
    pool.pause("alpha")
    try await Task.sleep(for:.milliseconds(2200))
    precondition(pool.recovery["alpha"] == .paused && pool.online["alpha"] == nil)
    pool.retry("alpha",immediately:true)
    for _ in 0..<100 where pool.online["alpha"] == nil { try await Task.sleep(for:.milliseconds(20)) }
    guard let restored = pool.online["alpha"] else { fatalError("resume failed") }
    pool.lost("alpha",socket:original)
    precondition(restored != original && pool.recovery["alpha"] == nil)
    pool.lost("alpha",socket:restored)
    for _ in 0..<180 where pool.online["alpha"] == nil { try await Task.sleep(for:.milliseconds(20)) }
    precondition(pool.online["alpha"] != nil && pool.online["beta"] == unaffected)
    pool.closeAll()
    precondition(pool.online.isEmpty && pool.recovery.isEmpty)
    print("PASS SSH retry / pause / resume / stale event / isolation / shutdown")
    let db = try Connection(root.appendingPathComponent("reader.sqlite"))
    try db.run("CREATE TABLE views(scope TEXT PRIMARY KEY,path TEXT,tab TEXT,line TEXT)")
    let m = Model()
    m.db = db
    let prefix = m.worktree.uuidString
    for key in [prefix+"A",prefix+"B",prefix+"local-browser",UUID().uuidString+"C"]{
      try db.run("INSERT INTO views VALUES(?,?,?,?)",[key,"sample.go",key==prefix+"A" ? "1":"2","1"])
    }
    try m.refreshSessions()
    precondition(m.sessions.map(\.id)==["B","A"])
    m.selectSession("A")
    precondition(m.thread=="A" && m.reading.tab == .code)
    m.reading.share=true
    m.selectSession("B")
    precondition(!m.reading.share && m.reading.tab == .diff && m.thread=="B")
    m.selectSession("C")
    precondition(m.thread=="B")
    m.selectSession("A")
    precondition(m.thread=="A" && m.reading.path=="sample.go")
    m.snippetID = "current"
    let args = Packet.Args(path: "sample.go", expected: "v", snippetID: "old", line: 2, end: 3)
    var packet = Packet(thread: "A", action: "show_code", text: "a\nb\nc", version: "v", args: args)
    try m.accept(packet)
    precondition(m.snippet == nil)
    packet.args?.snippetID = "current"
    try m.accept(packet)
    precondition(m.snippet?.text == "b\nc" && m.snippet?.start == 2)
    try db.run("PRAGMA query_only=ON")
    m.save()
    precondition(m.saveWarning != nil)
    m.selectSession("B")
    precondition(m.thread == "A" && m.reading.path == "sample.go")
    m.switchProject(root.path)
    precondition(m.transition == .idle && m.thread == "A")
    try db.run("PRAGMA query_only=OFF")
    m.save()
    precondition(m.saveWarning == nil)
    print("PASS session isolation / stale snippet / save failure and retry")
    setenv("TAKT_TEST_HOME",root.path,1)
    let server=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).deletingLastPathComponent().appendingPathComponent("takt-companion-server")
    let spaces = Model()
    precondition(spaces.defaults == nil)
    spaces.emptySpaces = [.init(id: UUID(), host: "test-host", number: 2),
                          .init(id: UUID(), host: "test-host", number: 1),
                          .init(id: UUID(), host: "", number: 1)]
    let snapshot = try JSONEncoder().encode(spaces.emptySpaces)
    let reloaded = Model()
    reloaded.emptySpaces = try JSONDecoder().decode([Model.EmptyWorkspace].self,from:snapshot)
    precondition(reloaded.emptySpaces == spaces.emptySpaces && reloaded.workspace.isEmpty)
    precondition(reloaded.emptySpaces.map(\.number) == [2,1,1])
    let id = reloaded.emptySpaces[0].id
    reloaded.pendingSpace = (id,"test-host","/tmp/demo")
    reloaded.markDisconnected()
    reloaded.completeBinding("test-host","/tmp/demo")
    precondition(reloaded.emptySpaces.count == 3)
    reloaded.pendingSpace = (id,"test-host","/tmp/demo")
    reloaded.completeBinding("","/tmp/demo")
    precondition(reloaded.emptySpaces.count == 3)
    reloaded.completeBinding("test-host","/tmp/demo")
    precondition(reloaded.emptySpaces.count == 2 && !reloaded.emptySpaces.contains { $0.id == id })
    print("PASS empty workspaces / round trip / machine isolation / bind")
    let browse=Model()
    func waitUntil(_ test:()->Bool) async throws {
      for _ in 0..<100 {
        if test(){return}
        try await Task.sleep(for:.milliseconds(50))
      }
      fatalError(browse.status)
    }
    for name in ["alpha","beta","alpha"]{
      let project=root.appendingPathComponent(name)
      let sub=project.appendingPathComponent("src")
      try FileManager.default.createDirectory(at:sub,withIntermediateDirectories:true)
      try name.write(to:sub.appendingPathComponent("same.swift"),atomically:true,encoding:.utf8)
      if browse.process.executableURL==nil{
        browse.start([server.path,"viewer",project.path,root.appendingPathComponent("ipc/s").path])
      }else{browse.switchProject(project.path)}
      try await waitUntil{browse.workspace==project.path && browse.rows.contains{$0.id=="src"}}
      precondition(!browse.reading.share)
      browse.expanded.insert("src")
      browse.request("list",["path":"src"])
      try await waitUntil{browse.rows.contains{$0.id=="src/same.swift"}}
      browse.request("show_code",["path":"src/same.swift"])
      try await waitUntil{browse.reading.text==name}
      browse.reading.share=true
    }
    try browse.input.fileHandleForWriting.close()
    print("PASS project switch / nested file / sharing reset")
    let ssh=SSHProject(destination:"user@devbox",root:"/home/dev/My Project's code/")
    precondition(ssh.valid && ssh.root=="/home/dev/My Project's code")
    precondition(!SSHProject(destination:"-option",root:"/tmp").valid)
    precondition(!SSHProject(destination:"devbox",root:"../other").valid)
    let home=root.appendingPathComponent("shell")
    let bin=home.appendingPathComponent(".local/bin")
    try FileManager.default.createDirectory(at:bin,withIntermediateDirectories:true)
    try FileManager.default.createSymbolicLink(at:bin.appendingPathComponent("takt-reader"),withDestinationURL:server)
    let project=home.appendingPathComponent("My Project's code")
    try FileManager.default.createDirectory(at:project,withIntermediateDirectories:true)
    let test=SSHProject(destination:"devbox",root:project.path)
    // The foreground viewer keeps a pending line read while the SSH sheet is open.
    let idle = Pipe()
    let pending = Task {
      for try await _ in idle.fileHandleForReading.bytes.lines {}
    }
    try await Task.sleep(for:.milliseconds(100))
    let picker = FolderBrowser()
    func waitForListing() async throws {
      for _ in 0..<200 where picker.busy { try await Task.sleep(for:.milliseconds(10)) }
      if picker.busy {
        try idle.fileHandleForWriting.close()
        throw NSError(domain:"FolderBrowser blocked by idle viewer",code:1)
      }
    }
    picker.start(test,executable:"/bin/sh",initial:home.path)
    try await waitForListing()
    precondition(picker.folders.contains(project.lastPathComponent) && picker.folders.contains(".local"))
    picker.visit(project.path)
    try await waitForListing()
    precondition(picker.path.hasSuffix(project.lastPathComponent) && picker.folders.isEmpty)
    let previous = picker.path
    picker.visit(project.path+"/missing")
    try await waitForListing()
    precondition(!picker.error.isEmpty && picker.path==previous)
    picker.visit(home.path)
    try await waitForListing()
    precondition(picker.error.isEmpty && picker.folders.contains(".local"))
    var created: String?
    let folderName = "New 日本語 ' $(echo literal)"
    picker.create(folderName) { created = $0 }
    try await waitForListing()
    precondition(created == picker.path + "/" + folderName && FileManager.default.fileExists(atPath:created!))
    picker.create(folderName) { _ in fatalError("duplicate accepted") }
    try await waitForListing()
    precondition(!picker.error.isEmpty)
    for invalid in ["..",".","../bad","", "test\nother"] { precondition(!FolderBrowser.validName(invalid)) }
    var motion = SidebarMotion()
    precondition(motion.move(60,1) == false && motion.move(70,0) == nil)
    motion = SidebarMotion()
    precondition(motion.move(-65,0) == true)
    motion = SidebarMotion()
    precondition(motion.move(3,25) == nil && motion.move(-100,0) == nil)
    print("PASS folder creation / duplicate / literal / sidebar back + forward / vertical")
    picker.stop()
    try idle.fileHandleForWriting.close()
    try await pending.value
    precondition(picker.host.isEmpty && picker.path.isEmpty)
    print("PASS folder picker / hidden / quoted / empty / recovery / cancel")
    let proc=Process(),out=Pipe(),input=Pipe()
    proc.currentDirectoryURL=home
    proc.executableURL=URL(fileURLWithPath:"/bin/sh")
    proc.arguments=["-c",test.command.suffix(4).joined(separator:" ")]
    proc.standardInput=input;proc.standardOutput=out
    try proc.run()
    try input.fileHandleForWriting.close()
    let ready=try JSONDecoder().decode(Packet.self,from:out.fileHandleForReading.readDataToEndOfFile())
    precondition(ready.ready==project.path)
    print("PASS SSH command / quoted path / server handshake on Mac")
  }
}
