import Foundation

func checkBackups(_ dir:URL) throws {
    let store = Notebook(url:dir.appendingPathComponent("restore-test/data.sqlite"))
    let manager = Backups(url:store.url)
    let suite = "test.takt."+UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer {defaults.removePersistentDomain(forName:suite)}
    defaults.set(16,forKey:HoldKey.preference)
    defaults.set(true,forKey:HoldKey.togglePreference)
    defaults.set("excluded-input-uid",forKey:Microphone.preference)
    defaults.set(4,forKey:"takt.zoomSteps")
    defaults.set("excluded",forKey:"testSecret")

    let settings = BackupPreferences(defaults)
    let local = try store.library(.add("/work")).current!
    let start = try store.history("/work",session:local)
    let first = try store.history("/work",.append(start.current!,"一つ目","memo"),session:local)
    let content = "日本語🌙\r\nabc"
    let state = ReaderState(host:"A",path:"Sources/Test.swift",diff:true,visible:false,changesOnly:false,
                            expanded:["Sources"],selection:NSRange(location:3,length:2),
                            digest:QuoteSource(path:"Sources/Test.swift",diff:true,content:content).digest,x:12,y:55)
    try store.saveReader(state,session:local)
    let reloaded = try store.readerState(local,host:"A")
    let wrongHost = try store.readerState(local,host:"B")
    precondition(reloaded == state && wrongHost == nil)
    precondition(String(content[state.range(in:content)!]) == "🌙" && state.range(in:content+"x") == nil)
    precondition(!ReaderState.valid("../file") && !ReaderState.valid("/outside") && !ReaderState.valid("a/.env"))
    try Connection(store.url).run("DROP TABLE branch_readers")
    _ = try store.library(.load("/work"))
    let parentID = first.current!.id
    let previous = try store.readerState(local,host:"A",branch:parentID)
    precondition(previous == state)
    var split = state
    split.split = true
    precondition(split.restoreSplit(content,hasRows:true) && !split.restoreSplit(content+"x",hasRows:true) && !split.restoreSplit(content,hasRows:false))
    var parent = state
    parent.visual = ReaderState.Visual(message:"reply",artifact:"review")
    try store.saveReader(parent,session:local,branch:parentID)
    try Connection(store.url).run("DROP TABLE branch_recipients")
    let migrated = try store.history("/work",session:local)
    precondition(migrated.recipient == nil)
    _ = try store.history("/work",.recipient(first.current!,nil,.pi),session:local)
    try Connection(store.url).run("DROP TABLE branch_navigation")
    let child = try store.history("/work",.fork(first.current!,first.current!.head,"調査"),session:local)
    let childID = child.current!.id
    _ = try store.history("/work",.fold(child.current!,parentID,true),session:local)
    try store.saveConversationPosition(first.current!.head,branch:first.current!,session:local)
    try store.saveConversationPosition(first.current!.head,branch:child.current!,session:local)
    let inherited = try store.history("/work",session:local)
    precondition(inherited.readingMessage == first.current!.head)
    try store.saveConversationPosition(nil,branch:child.current!,session:local)
    let following = try store.history("/work",session:local)
    precondition(following.readingMessage == nil)
    let empty = try store.readerState(local,host:"A",branch:childID)
    precondition(empty == nil)
    let patch = "@@ -1 +1,2 @@\n-a\n+b\n+c\n@@ -9 +10 @@\n-d\n+e"
    let rows = PatchRow.parse(patch)
    split = ReaderState(host:"A",path:state.path,diff:true,visible:false,changesOnly:false,
                        expanded:["Sources"],selection:nil,
                        digest:QuoteSource(path:state.path,diff:true,content:patch).digest,x:0,y:0,split:true)
    split.splitSelection = PatchSelection(right:true,anchor:2,end:1)
    try store.saveReader(split,session:local,branch:childID)
    let storedSplit = try store.readerState(local,host:"A",branch:childID)!
    precondition(storedSplit.restoredSelection(patch,rows:rows) == split.splitSelection)
    precondition(storedSplit.restoredSelection(patch+"x",rows:rows) == nil)
    for invalid in [PatchSelection(right:false,anchor:1,end:2),PatchSelection(right:true,anchor:1,end:4),
                    PatchSelection(right:true,anchor:-1,end:Int.max)] {
        var broken = split
        broken.splitSelection = invalid
        precondition(broken.restoredSelection(patch,rows:rows) == nil)
    }
    _ = try store.history("/work",.select(parentID),session:local)
    let separate = try store.library(.create(local.space,"別")).current!
    // Simulate the previous schema in the disposable test database.
    try Connection(store.url).run("DROP TABLE run_instructions")
    try Connection(store.url).run("DROP TABLE pi_model_choices")
    try Connection(store.url).run("DROP TABLE usage_records")
    let old = try store.history("/work",session:separate)
    let task = RunLedger(url:store.url,id:UUID().uuidString)
    do {
        try store.saveConversationPosition(nil,branch:first.current!,session:separate)
        fatalError("wrong session")
    } catch is Failure {}
    let model = PiModel(["provider":"deepseek","id":"test-model"])!
    let pi = try store.history("/work",.begin(old.current!,"pi-before-backup","fixture",.pi,"fixture",false,
                                             choice:PiChoice(host:"test-host",cwd:"/work",model:model)),session:separate)
    try RunLedger(url:store.url,id:"pi-before-backup").checkpointCommands([],usage:.init(source:.pi,total:123))
    let replied = try store.history("/work",.finish(pi.current!,"pi-before-backup","response",.completed),session:separate)
    let started = try store.history("/work",.begin(replied.current!,task.id,"fixture",.codex,"fixture",false),session:separate)
    try task.enqueue("送信待ち",agent:.codex)
    let unrelated = try store.readerState(separate,host:"A")
    precondition(unrelated == nil)
    _ = try store.library(.select(local.id))
    let live = try Connection(store.url)
    try live.run("PRAGMA wal_autocheckpoint=0")
    let second = try store.history("/work",.append(first.current!,"二つ目","memo"),session:local)
    do {
        try store.saveConversationPosition(second.current!.head,branch:child.current!,session:local)
        fatalError("outside fork ancestry")
    } catch is Failure {}
    let draft = ComposerDraft(text:"未送信の質問",quote:"sample.swift 1–3")
    _ = try store.history("/work",.saveDraft(second.current!,nil,draft),session:local)
    let file = dir.appendingPathComponent("export.taktbackup")
    let terminalPin = Snapshot(host:"local",sessions:[],session:"one",block:"block-a",remoteCount:0)
    try store.rememberLocalTerminal(terminalPin,for:local)
    try manager.save(manager.capture(settings),to:file)
    try store.rememberLocalTerminal(Snapshot(host:"local",sessions:[],session:"one",block:"block-b",remoteCount:0),for:local)
    let bytes = try Data(contentsOf:file)
    precondition(bytes.range(of:Data("excluded".utf8)) == nil)
    let snapshot = try manager.read(file)
    precondition(snapshot.settings.zoom == 4)
    precondition(snapshot.settings.recording == .init(key:16,toggle:true))
    defaults.set("this-mac",forKey:Microphone.preference)
    defaults.set(19,forKey:HoldKey.preference)
    defaults.set(false,forKey:HoldKey.togglePreference)
    defaults.set(true,forKey:"jev.enabled")
    snapshot.settings.apply(defaults)
    precondition(BackupPreferences(defaults).recording == .init(key:19,toggle:false))
    precondition(!defaults.bool(forKey:"jev.enabled"))
    var plist = try PropertyListSerialization.propertyList(from:bytes,format:nil) as! [String:Any]
    var preferences = plist["settings"] as! [String:Any]
    let variant = dir.appendingPathComponent("variant.taktbackup")
    func saveVariant() throws {
        plist["settings"] = preferences
        try PropertyListSerialization.data(fromPropertyList:plist,format:.binary,options:0).write(to:variant)
    }
    preferences.removeValue(forKey:"recording")
    try saveVariant()
    let legacy = try manager.read(variant)
    legacy.settings.apply(defaults,restoreRecording:true)
    precondition(legacy.settings.recording == nil && defaults.integer(forKey:HoldKey.preference) == 19)
    preferences["recording"] = ["key":12,"toggle":true]
    try saveVariant()
    do {_ = try manager.read(variant);fatalError("invalid recording key")} catch is Failure {}
    snapshot.settings.apply(defaults,restoreRecording:true)
    precondition(BackupPreferences(defaults).recording == .init(key:16,toggle:true))
    precondition(defaults.string(forKey:Microphone.preference) == "this-mac")
    defaults.set(0,forKey:HoldKey.preference)
    BackupPreferences(defaults).apply(defaults,restoreRecording:true)
    precondition(defaults.integer(forKey:HoldKey.preference) == 0)
    print("PASS recording shortcut backup / opt-in restore / local microphone / legacy / invalid key")
    _ = try store.history("/work",.append(second.current!,"三つ目","memo"),session:local)
    let bad = Archive(version:1,created:Date(),database:Data(),digest:snapshot.digest,settings:settings)
    do {try manager.restore(bad,current:settings);fatalError("accepted broken archive")} catch is Failure {}
    let intact = try store.history("/work",session:local)
    precondition(intact.messages.count == 3)
    try manager.restore(snapshot,current:settings)
    let restoredTerminal = try store.localTerminal(local)
    precondition(restoredTerminal?.sameTerminal(as:terminalPin) == true)
    print("PASS local terminal backup / restore exact workspace binding")
    let restored = try store.history("/work",session:local)
    let restoredTask = try store.history("/work",session:separate)
    precondition(restoredTask.runs[started.current!.head]?.instructions == ["未送信 · 送信待ち"])
    let choice = try PiChoice.latest(store.url,branch:restoredTask.current!,host:"test-host",cwd:"/work",session:"fixture")
    precondition(choice == model && restoredTask.runs[pi.current!.head]?.requestedModel == model)
    precondition(restoredTask.runs[pi.current!.head]?.usage == .init(source:.pi,total:123))
    print("PASS usage migration / no shell command / restored Pi count")
    print("PASS Pi model migration / backup restore / metadata")
    let newChannel = RunLedger(url:store.url,id:task.id)
    precondition(newChannel.instruction == nil)
    print("PASS pre-instruction schema upgrade / backup receipts / no automatic dispatch")
    let recoveredReader = try store.readerState(local,host:"A")
    precondition(recoveredReader == state)
    let reopened = Notebook(url:store.url)
    let restoredTree = try reopened.history("/work",session:local)
    precondition(restoredTree.recipient == .pi)
    precondition(restoredTree.collapsed.contains(parentID) && restoredTree.trail.next(in:restoredTree)?.id == childID)
    print("PASS branch navigation migration / backup restore")
    let restoredParent = try reopened.readerState(local,host:"A",branch:parentID)
    let restoredChild = try reopened.readerState(local,host:"A",branch:childID)
    let other = try reopened.readerState(separate,host:"A",branch:parentID)
    let foreign = try reopened.readerState(local,host:"B",branch:parentID)
    precondition(restoredParent == parent && restoredChild == split && other == nil && foreign == nil)
    precondition(restoredChild?.restoredSelection(patch,rows:rows) == split.splitSelection)
    print("PASS split selection / reverse range / missing side / hunk boundary / stale patch / backup")
    print("PASS reader upgrade / fork and parent independence / visual identity / backup and reopen")
    print("PASS reader restore / host and session isolation / UTF16 range / content change / backup")
    precondition(restored.readingMessage == first.current!.head)
    print("PASS branch scroll position / shared ancestor / follow latest / session isolation / backup")
    precondition(restored.saved == draft)
    precondition(restored.messages.map(\.body) == ["一つ目","二つ目"])
    for i in 1...9 {try manager.daily(settings,now:Date(timeIntervalSince1970:Double(i)*86400))}
    let names = try FileManager.default.contentsOfDirectory(atPath:manager.directory.path)
    precondition(names.filter{$0.hasPrefix("daily-")}.count == 7 && names.contains("daily-9.taktbackup"))
    let safety = try manager.read(manager.directory.appendingPathComponent(names.first{$0.hasPrefix("before-")}!))
    try manager.restore(safety,current:settings)
    let recovered = try store.history("/work",session:local)
    precondition(recovered.messages.count == 3)
    let unsupported = dir.appendingPathComponent("unsupported.sqlite")
    try Connection(unsupported).run("PRAGMA user_version=999")
    do {_ = try Notebook(url:unsupported).library(.load("/example"));fatalError("accepted future DB")} catch is Failure {}
    let cyclic = dir.appendingPathComponent("cyclic.sqlite")
    try Connection(store.url).copyPages(to:Connection(cyclic))
    try Connection(cyclic).run("UPDATE takt_messages SET parent=id")
    do {_ = try Backups(url:cyclic).capture(settings);fatalError("accepted cyclic messages")} catch is Failure {}
    withExtendedLifetime(live){}
    print("PASS WAL snapshot / preference allowlist / invalid backup / restore / safety copy / 7 days")
}
