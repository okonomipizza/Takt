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
    for (ext,source) in [("go","package p\n// func Fake() {}\nfunc (x X) Read() {\n}\n"),
                         ("swift","struct Box {\n  func Read() {\n  }\n}"),
                         ("zig","// fn Fake() void {}\npub fn Read() void {\n}\n")] {
      let rows = TreeInk.analyze(source,ext:ext).rows
      precondition(rows.contains{$0.label.contains("Read") && $0.end > $0.start} &&
                   !rows.contains{$0.label.contains("Fake")},ext+" declaration index "+rows.description)
    }
    let patch = PatchLayout("@@ -1 +1 @@\n-abc🍎\n\\ No newline at end of file\n+abc🍏\n\\ No newline at end of file\n@@ -9,0 +10 @@\n+extra\n")
    precondition(patch.hunks == [0,2] && patch.rows.count == 4 && patch.spans.count == 2)
    precondition(patch.rows[1].left?.noNewline == true && patch.rows[1].right?.noNewline == true)
    precondition(patch.rows[3].right?.number == 10 && patch.rows[3].left == nil)
    print("PASS scope Go Swift Zig / hunk map / no newline / emoji")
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
    m.request("resolve_symbol", ["path":"a.go"])
    let stale = m.requests["document"]!
    m.request("show_code", ["path":"b.go"])
    let newest = m.requests["document"]!
    let oldArgs = Packet.Args(path:"a.go", lane:"document", requestID:stale)
    try m.accept(Packet(thread:"A", action:"resolve_symbol", text:"/a.go:3:2", args:oldArgs))
    precondition(m.requests["document"] == newest)
    let newArgs = Packet.Args(path:"b.go", lane:"document", requestID:newest)
    try m.accept(Packet(thread:"A", action:"show_code", text:"B", args:newArgs))
    try m.accept(Packet(thread:"A", action:"show_code", text:"A", args:oldArgs))
    try m.accept(Packet(thread:"A", action:"show_code", error:"obsolete", args:oldArgs))
    precondition(m.reading.text == "B" && m.status != "obsolete")
    m.request("show_code", ["path":"c.go"])
    let cancelled = m.requests["document"]!
    m.cancelRequest()
    try m.accept(Packet(thread:"A", action:"show_code", text:"C",
      args:Packet.Args(path:"c.go", lane:"document", requestID:cancelled)))
    precondition(m.reading.text == "B" && m.loadingPath == nil)
    m.request("list", ["path":"one"])
    m.request("list", ["path":"two"])
    for dir in ["two","one"] {
      let lane = "tree:" + dir
      try m.accept(Packet(thread:"A", action:"list",
        args:Packet.Args(path:dir,lane:lane,requestID:m.requests[lane]), files:[]))
      precondition(m.directories[dir] != nil)
    }
    m.reading.path = "sample.go"
    print("PASS request ownership / stale error / cancel / independent directories")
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
    let now = ContinuousClock.now
    m.gesture("test",active:true)
    precondition(m.shouldHold(at:now.advanced(by:.seconds(12))))
    m.gesture("test",active:false)
    m.lastInteraction = now
    precondition(m.shouldHold(at:now.advanced(by:.milliseconds(7900))))
    precondition(!m.shouldHold(at:now.advanced(by:.seconds(8))))
    m.lastInteraction = nil
    let command = Packet(thread:"A",action:"show_code",text:"abc",version:"v",canDefer:true,ack:"1",args:.init(path:"demo.go"))
    try m.accept(command)
    try m.accept(command)
    precondition(m.pending.isEmpty)
    m.followMode = .pin
    var held = command
    held.thread = "other"
    for _ in 0..<21 { try m.accept(held) }
    precondition(m.pending.count == 20 && m.thread == "A")
    m.pending.removeAll()
    held.canDefer = nil
    try m.accept(held)
    precondition(m.pending.isEmpty && m.thread == "A")
    m.followMode = .auto
    m.reading.offset = CGPoint(x:80,y:250)
    let firstVisit = m.visit
    for i in 0..<51 {
      var step = command
      step.args?.path = "step-\(i).go"
      try m.accept(step)
    }
    precondition(m.trail.back.count == 50)
    m.navigate(forward:false)
    let token = m.requests["document"]!
    try m.accept(Packet(thread:"A",action:"show_code",text:"abc",version:"v",
       args:.init(path:"step-49.go",lane:"document",requestID:token)))
    precondition(m.reading.path == "step-49.go" && m.trail.forward.count == 1)
    m.selectSession("B")
    m.selectSession("A")
    precondition(m.trail.forward.count == 1 && m.trail.back.count == 49)
    precondition(firstVisit.offset.x == 80)
    let diagramJSON = #"{"schemaVersion":1,"type":"artifact","format":"diagram","id":"same","title":"案","content":{"nodes":[{"id":"skip","label":"曲送り","file":"sample.go","line":4}],"edges":[]}}"#
    let deferred = Packet(thread:"held",action:"show_diagram",canDefer:true,ack:"2",args:.init(diagram:diagramJSON),versions:["sample.go":"v"])
    m.followMode = .pin
    try db.run("CREATE TEMP TRIGGER fail_index BEFORE INSERT ON reader_sessions BEGIN SELECT RAISE(ABORT,'fixture'); END")
    try m.accept(deferred)
    let rejected = try m.diagramStore(for:"held").entries()
    precondition(rejected.isEmpty && m.pending.isEmpty)
    try db.run("DROP TRIGGER fail_index")
    try m.accept(deferred)
    precondition(m.pending.count == 1 && m.thread == "A")
    m.pending.removeAll()
    try m.refreshSessions()
    m.selectSession("held")
    precondition(m.current == nil && m.entries.count == 1 && m.reading.tab == .diagram)
    m.request("show_code",["path":"late.go"])
    let lateID = m.requests["document"]!
    try m.load(m.entries[0].id)
    try m.accept(Packet(thread:"held",action:"show_code",text:"late",args:.init(path:"late.go",lane:"document",requestID:lateID)))
    precondition(m.reading.tab == .diagram)
    m.reading = ReadingState(path:"a.go",text:"@@ patch",version:"v",tab:.diff,diffHead:"head",diffFocus:12)
    let diffVisit = m.visit
    m.requestVisit(diffVisit)
    let restoreID = m.requests["document"]!
    try m.accept(Packet(thread:"held",action:"show_diff",text:"@@ patch",version:"v",args:.init(path:"a.go",lane:"document",requestID:restoreID),head:"head"))
    precondition(m.reading.diffFocus == 12)
    m.applyObservation(Packet(head:"other",patchVersion:"v"))
    precondition(m.watchWarning != nil)
    try migration(root:root,json:diagramJSON)
    try await layoutCheck(root:root)
    print("PASS deferred diagram / late code cancellation / Diff focus / HEAD only")
    print("PASS follow / pin / history cap and reopen / save retry")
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

  @MainActor static func migration(root:URL,json:String) throws {
    let old = root.appendingPathComponent("prior.sqlite")
    let copy = root.appendingPathComponent("upgrade.sqlite")
    let host = UUID(), worktree = UUID()
    var sequences = [[UUID]]()
    do {
      let db = try Connection(old)
      try db.run("CREATE TABLE views(scope TEXT PRIMARY KEY,path TEXT,tab TEXT,line TEXT)")
      for thread in ["One","Two"] {
        try db.run("INSERT INTO views VALUES(?,?,?,?)",[worktree.uuidString+thread,"","0","1"])
        let diagrams = try CompanionDiagrams(db:db,scope:.init(host:host,worktree:worktree,thread:thread))
        var ids = [UUID]()
        for i in 0..<5 {
          ids.append(try diagrams.append(json,revisions:["sample.go":"v"],parent:i == 1 || i == 2 ? ids[0] : nil))
        }
        try diagrams.select(ids[2])
        try diagrams.toggleBookmark(ids[2])
        try diagrams.save(.init(zoom:1.5,x:15,y:32,node:"skip"),for:ids[2])
        sequences.append(ids)
      }
    }
    try FileManager.default.copyItem(at:old,to:copy)
    for (i,thread) in ["One","Two"].enumerated() {
      for pass in [0,1,2] {
        let model = Model()
        model.db = try Connection(pass == 2 ? old : copy)
        model.host = host; model.worktree = worktree
        try model.refreshSessions()
        model.selectSession(thread)
        precondition(model.current == sequences[i][2] && model.camera.x == 15)
        precondition(model.entries.map(\.id) == sequences[i] && model.entries[2].bookmarked)
        precondition(model.entries[1].parent == sequences[i][0] && model.entries[2].parent == sequences[i][0])
        precondition(model.trail.back.count == (pass == 1 ? 50:0))
        if pass == 0 {
          for j in 0..<51 {model.display(ReadingState(path:"f\(j)",version:"v"),requestID:nil,record:true)}
          precondition(model.save())
        }
      }
    }
    print("PASS copied prior schema / 2 threads x 5 diagrams / cursor 3 / forks / camera / bookmark / history / rollback")
  }

  @MainActor static func layoutCheck(root:URL) async throws {
    for width in [500,699,700,1100] {
      for dark in [false,true] {
        let model = Model()
        model.process.executableURL = URL(fileURLWithPath:"/usr/bin/true")
        model.status = "接続済み"
        model.branch = "feature/example"
        model.reading = ReadingState(path:"example.go",text:"package main\nfunc main() {}\n",version:"demo")
        if width == 500 {
          model.saveWarning = "閲覧位置を保存できません"
          model.reading.share = true
          model.pending = [PendingView(thread:"test",action:"show_code",path:"test",version:"v",line:1,end:1,diagram:nil)]
        }
        let view = Reader(m:model).environment(\.colorScheme,dark ? .dark:.light)
          .environment(\.dynamicTypeSize,dark ? .xxLarge:.large)
        let host = NSHostingController(rootView:view)
        let window = NSWindow(contentViewController:host)
        window.setContentSize(.init(width:width,height:440))
        window.appearance = NSAppearance(named:dark ? .darkAqua:.aqua)
        try await Task.sleep(for:.milliseconds(80))
        host.view.layoutSubtreeIfNeeded()
        let rect = host.view.bounds
        precondition(rect.width <= CGFloat(width)+1 && rect.height <= 500)
        guard let rep = host.view.bitmapImageRepForCachingDisplay(in:rect) else {fatalError("bitmap")}
        host.view.cacheDisplay(in:rect,to:rep)
        let file = URL(fileURLWithPath:".build/layout-\(width)-\(dark).png")
        try rep.representation(using:.png,properties:[:])!.write(to:file)
        window.contentViewController = nil
      }
    }
    print("PASS Reader offscreen layout / light, dark, enlarged / 500 699 700 1100")
  }
}
