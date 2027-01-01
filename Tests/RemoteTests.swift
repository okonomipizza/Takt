import os
import Foundation

func checkRemote(_ dir:URL) async throws {
    let physical = dir.path.hasPrefix("/var/") ? URL(fileURLWithPath:"/private"+dir.path) : dir
    let root = physical.appendingPathComponent("remote project",isDirectory:true)
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
    try await checkBlockedRelay(root)
    let sample = root.appendingPathComponent("日本語 file.txt")
    try "作業中".write(to:sample,atomically:true,encoding:.utf8)
    let store = Notebook(url:dir.appendingPathComponent("machines.db"))
    let local = try store.library(.add(root.path))
    let a = RemoteFolder(registration:"registration",server:"server-a",label:"dev",path:root.path)
    let b = RemoteFolder(registration:"registration",server:"server-b",label:"dev",path:root.path)
    let remote = try store.library(.remote(a))
    do {
        let project = try store.library(.create(remote.current!.space,"作業中")).current!
        let original = try store.history(project.path,session:project).current!
        let answer = try store.history(project.path,.append(original,"説明","Pi"),session:project).current!
        let fork = try store.history(project.path,.fork(answer,answer.head,"補足"),session:project).current!
        let draft = ComposerDraft(text:"続き",tray:ContextTray())
        _ = try store.history(project.path,.saveDraft(fork,nil,draft),session:project)
        var replacement = a
        replacement.terminal = .init(session:"next",block:"new-block")
        let rebound = try store.library(.remote(replacement))
        precondition(rebound.current == project && rebound.remote == replacement)
        let afterRestart = try Notebook(url:store.url).library(.load(""))
        precondition(afterRestart.current == project && afterRestart.remote == replacement)
        let kept = try store.history(project.path,session:afterRestart.current)
        precondition(kept.current == fork && kept.saved == draft)
        _ = try store.library(.remote(a))
    }
    let changed = try store.library(.remote(b))
    precondition(changed.current?.space != remote.current?.space && changed.remote == b)
    print("PASS rebind remote terminal / active session, fork and draft / server isolation")
    let restored = try store.library(.load(root.path))
    precondition(changed.spaces.count == 3 && remote.current?.scope != local.current?.scope && restored.remote == b)
    precondition(!RemoteFolder.valid("/tmp/../etc") && !RemoteFolder.valid("/") && !RemoteFolder.valid("relative"))
    do {try a.check(root.path+"other/secret");fatalError("sibling")} catch is Failure {}
    let fixture = root.appendingPathComponent("fixture.sh")
    try simulatedCLI.write(to:fixture,atomically:true,encoding:.utf8)
    let fake = Rex {args in
        if args == ["hosts","--json"] {return Data(#"{"hosts":[{"host":{"id":"registration","label":"dev"}}]}"#.utf8)}
        if args == ["api","call","server.status"] {return Data(#"{"host_id":"local"}"#.utf8)}
        guard args.starts(with:["-S","dev"]) else {throw Failure("local fallback")}
        let command = Array(args.dropFirst(2))
        switch command.first {
        case "api": return Data(#"{"host_id":"server-a"}"#.utf8)
        case "ls":return Data(#"{"sessions":[{"session_id":"s","label":"project"}]}"#.utf8)
        case "block":
            if command[1]=="ls" {
                return Data(#"{"blocks":[{"block_id":"bad","host_id":"local","creator_name":"com.superlogical.terminal"},{"block_id":"good","host_id":"server-a","creator_name":"com.superlogical.terminal"}]}"#.utf8)
            }
            precondition(command[3]=="good")
            if command.last=="pwd" {return try JSONSerialization.data(withJSONObject:["pwd":root.path])}
            return try JSONSerialization.data(withJSONObject:["status":"ok","path":root.path,"entries":[["name":"日本語 file.txt","file":true],["name":"資料 folder","file":false],["name":".hidden","file":false],["name":"../up","file":false]],"truncated":false] as [String:Any])
        case "run":
            guard let index = command.firstIndex(of:"--") else {throw Failure("script")}
            if command[index+1]=="/bin/bash" {
                precondition(!command.joined().contains("fixture-prompt"))
                let worker = Process()
                worker.executableURL = URL(fileURLWithPath:"/bin/bash")
                let agent = command[index+7]
                precondition(agent=="codex" || agent=="pi")
                worker.arguments = Array(command[(index+2)...(index+6)])+["/bin/bash",fixture.path,agent]
                if agent == "pi",command.contains("--provider") {
                    guard command.suffix(4).first == "--provider" else {throw Failure("unexpected Pi flags")}
                    worker.arguments! += Array(command.suffix(4))
                }
                worker.standardInput = FileHandle.nullDevice
                try worker.run()
                return Data()
            }
            guard command[index+1]=="/bin/sh" else {throw Failure("shell")}
            let task = Process()
            task.executableURL = URL(fileURLWithPath:"/bin/sh")
            task.arguments = Array(command.dropFirst(index+2))
            try task.run()
            task.waitUntilExit()
            if task.terminationStatus != 0 {throw Failure("test transfer")}
            return Data()
        case "cp":
            if command[2].hasPrefix(":/tmp/takt-rpc-") {
                let bytes = try Data(contentsOf:URL(fileURLWithPath:command[1]))
                try bytes.write(to:URL(fileURLWithPath:String(command[2].dropFirst())),options:.atomic)
                return Data()
            }
            if command[1].hasPrefix(":/tmp/takt-rpc-") {
                let bytes = try Data(contentsOf:URL(fileURLWithPath:String(command[1].dropFirst())))
                try bytes.write(to:URL(fileURLWithPath:command[2]),options:.atomic)
                return Data()
            }
            precondition(command[1].hasPrefix(":/tmp/takt-"))
            try FileManager.default.copyItem(atPath:String(command[1].dropFirst()),toPath:command[2])
            return Data()
        default:throw Failure("unexpected operation")
        }
    }
    let terminals = [RemoteTerminal(session:"one",block:"first",title:"task",path:a.path),
                     RemoteTerminal(session:"two",block:"second",title:"task",path:a.path)]
    let machine = RemoteServer(host:RexHost(id:a.registration,label:a.label),server:a.server,terminals:terminals,sessions:[])
    do {_ = try machine.resolve(a);fatalError("ambiguous terminal")} catch is Failure {}
    var bound = a
    bound.terminal = .init(session:"two",block:"second")
    try await verifyPinnedQueries(bound)
    let picked = try machine.resolve(bound)
    precondition(picked.block == "second" && bound.key == a.key)
    let encoded = try JSONEncoder().encode(bound)
    let decoded = try JSONDecoder().decode(RemoteFolder.self,from:encoded)
    precondition(decoded == bound)
    let closed = RemoteServer(host:machine.host,server:a.server,terminals:[terminals[0]],sessions:[])
    do {_ = try closed.resolve(decoded);fatalError("closed terminal fallback")} catch is Failure {}
    let exact = try closed.resolve(a)
    precondition(exact.block == "first")
    for path in ["/unrelated","", "/tmp/e\u{301}"] {
        let other = RemoteServer(host:machine.host,server:a.server,terminals:[RemoteTerminal(session:"one",block:"first",title:"task",path:path)],sessions:[])
        let legacy = RemoteFolder(registration:a.registration,server:a.server,label:a.label,path:"/tmp/é")
        do {_ = try other.resolve(legacy);fatalError("unrelated terminal selected")} catch is Failure {}
    }
    let noCalls = Rex {_ in fatalError("stale target reached transport")}
    let composed = RemoteFolder(registration:a.registration,server:a.server,label:a.label,path:"/tmp/é")
    let staleLink = HarnessLink(host:a.server,cwd:"/tmp/e\u{301}",thread:UUID().uuidString,turn:"turn")
    for agent in [Harness.codex,.pi] {
        for host in [a.server,"other"] {
            do {
                _ = try await noCalls.askRemote(agent,folder:composed,session:"s",prompt:"fixture",ledger:nil,
                    saveHost:host,previous:host == a.server ? staleLink:nil) {_,_ in}
                fatalError("different workspace")
            } catch is Failure {}
        }
    }
    do {_ = try await noCalls.remoteList(root,folder:bound,block:"first");fatalError("changed block")} catch is Failure {}
    do {_ = try await noCalls.remoteRead(root.appendingPathComponent("a"),folder:bound,session:"one",diff:false);fatalError("changed session")} catch is Failure {}
    for duplicate in [false,true] {
        let invalid = Rex { args in
            if args == ["hosts","--json"] {
                return Data((duplicate ? #"{"hosts":[{"host":{"id":"registration","label":"dev"}},{"host":{"id":"registration","label":"dev2"}}]}"# : #"{"hosts":[{"host":{"id":"registration","label":"dev"}}]}"#).utf8)
            }
            guard !duplicate,args == ["api","call","server.status"] else {fatalError("ambiguous route reached remote")}
            return Data(#"{"host_id":"server-a"}"#.utf8)
        }
        do {_ = try await invalid.remotePrefix(a);fatalError("ambiguous route")} catch is Failure {}
    }
    print("PASS remote legacy exact path / pinned read / duplicate registration / local identity collision")
    var picker = RemotePickerRoute()
    _ = try picker.update(closed)
    precondition(picker.terminal?.session == "one")
    picker.path = "/custom"
    _ = try picker.update(machine)
    precondition(picker.path == "/custom" && picker.terminal?.block == "first")
    picker.select(terminals[1])
    let warning = try picker.update(closed)
    precondition(!warning.isEmpty && picker.terminal == nil && picker.path.isEmpty)
    _ = try picker.update(closed)
    precondition(picker.terminal == nil)
    picker.select(terminals[0])
    let moved = RemoteTerminal(session:"different",block:"first",title:"task",path:a.path)
    _ = try picker.update(RemoteServer(host:machine.host,server:a.server,terminals:[moved],sessions:[]))
    precondition(picker.terminal == nil && picker.path.isEmpty)
    do {
        _ = try picker.update(RemoteServer(host:machine.host,server:"other",terminals:terminals,sessions:[]))
        fatalError("picker switched server")
    } catch is Failure {}
    precondition(picker.serverID == a.server)
    print("PASS remote picker refresh / preserve path / closed terminal / changed session / no single fallback")
    let permission = RemoteIssue.describe(Failure("private-host: Permission denied"))
    precondition(permission.contains("認証") && !permission.contains("private-host"))
    precondition(RemoteIssue.describe(Failure("context deadline exceeded")).contains("タイムアウト"))
    precondition(RemoteIssue.describe(Failure("No route to host")).contains("到達"))
    print("PASS remote terminal binding / ambiguous target / closed terminal / redacted diagnostic")
    let registered = RexHost(id:"registration",label:"dev")
    for (status,detail,expected) in [("reachable","",HostDiagnosis.reachable),("reachable","changed",.identity),
        ("unreachable_from_here","ssh: private-host Permission denied (publickey,password)",.ssh),
        ("unreachable_from_here","timeout",.unreachable),("down","",.down),("unreachable","",.unknown)] {
        let probe = Rex {args in
            if args == ["hosts","--json"] {return Data(#"{"hosts":[{"host":{"id":"registration","label":"dev"}}]}"#.utf8)}
            precondition(args == ["hosts","check","dev","--json"])
            return try JSONSerialization.data(withJSONObject:["hosts":[["id":"registration","label":"dev","status":status,"detail":detail]]])
        }
        let actual = try await probe.diagnoseHost(registered)
        precondition(actual == expected && !actual.message.contains("private-host"))
    }
    let duplicate = Rex {args in
        precondition(args == ["hosts","--json"])
        return Data(#"{"hosts":[{"host":{"id":"registration","label":"dev"}},{"host":{"id":"other","label":"DEV"}}]}"#.utf8)
    }
    do {_ = try await duplicate.diagnoseHost(registered);fatalError("ambiguous label")} catch is Failure {}
    do {_ = try HostDiagnosis.parse(Data(#"{"hosts":[{"id":"other","label":"dev","status":"reachable"}]}"#.utf8),for:registered);fatalError("changed id")} catch is Failure {}
    print("PASS Rex host check / single target / exact status / SSH / redaction / case collision / changed id")
    for stage in ["サーバー照合","セッション一覧","端末一覧"] {
        let refused = Rex { args in
            if args == ["hosts","--json"] {return Data(#"{"hosts":[{"host":{"id":"registration","label":"dev"}}]}"#.utf8)}
            if args == ["api","call","server.status"] {return Data(#"{"host_id":"here"}"#.utf8)}
            if args[2] == "api" && stage != "サーバー照合" {return Data(#"{"host_id":"there"}"#.utf8)}
            if args[2] == "ls" && stage == "端末一覧" {return Data(#"{"sessions":[{"session_id":"one","label":"test"}]}"#.utf8)}
            throw Failure("private-host: Permission denied")
        }
        do {_ = try await refused.remote(registered);fatalError("unexpected remote connection")}
        catch let error as Failure {
            let reason = error.localizedDescription
            precondition(reason.contains(stage) && reason.contains("拒否") && !reason.contains("private-host"))
        }
    }
    print("PASS remote route / failure stage / private details redacted")
    let route = try await fake.remote(registered)
    precondition(route.routeSummary.contains("1 端末") && route.terminals.first?.block == "good")
    for collision in ["session","terminal","foreign","editor","empty"] {
        let ambiguous = Rex { args in
            if args == ["hosts","--json"] {return Data(#"{"hosts":[{"host":{"id":"registration","label":"dev"}}]}"#.utf8)}
            if args == ["api","call","server.status"] {return Data(#"{"host_id":"here"}"#.utf8)}
            guard args.starts(with:["-S","dev"]) else {fatalError("wrong route")}
            switch args[2] {
            case "api":return Data(#"{"host_id":"there"}"#.utf8)
            case "ls":
                let ids = ["one",collision == "session" ? "one":"two"]
                return try JSONSerialization.data(withJSONObject:["sessions":ids.map{["session_id":$0,"label":"same"]}])
            case "block":
                guard args[3] == "ls" else {fatalError("queried ambiguous pane before validation")}
                let second = args.contains("two")
                let block = ["host_id":second && collision == "foreign" ? "other":"there",
                             "creator_name":second && collision == "editor" ? "editor":"com.superlogical.terminal",
                             "block_id":second && collision == "empty" ? "":"shared"]
                return try JSONSerialization.data(withJSONObject:["blocks":[block]])
            default:fatalError("unexpected command")
            }
        }
        do {_ = try await ambiguous.remote(registered);fatalError("ambiguous terminal accepted")}
        catch let e as Failure {precondition(e.localizedDescription.contains("一意"))}
    }
    print("PASS route / foreign terminal excluded / duplicate sessions and blocks refused")
    let target = try await fake.setupTarget(root,remote:a)
    let staleTarget = SetupTarget(root:root,remote:a,host:target.host,session:"stale",block:target.block)
    do {_ = try await fake.checkSetupAgent(.pi,target:staleTarget);fatalError("stale terminal")} catch is Failure {}
    do {_ = try await fake.setupTarget(sample,remote:a);fatalError("wrong root")} catch is Failure {}
    for agent in Harness.allCases {
        let setup = try await fake.checkSetupAgent(agent,target:target)
        let report = try await fake.diagnoseRemote(agent,folder:a){_ in}
        precondition(setup == report)
        precondition(report.contains("双方向通信") && report.contains(agent == .pi ? "deepseek":"読み取り専用"))
    }
    do {
        _ = try await fake.diagnoseRemote(.pi,folder:b){_ in}
        fatalError("wrong diagnostic server")
    } catch is Failure {}
    print("PASS remote diagnostics / Codex / Pi provider list / wrong server")
    let snap = try await fake.connectRemote(a)
    precondition(snap.sameTerminal(as:snap))
    let switched = Snapshot(host:snap.host,sessions:snap.sessions,session:snap.session,block:"other",remoteCount:0)
    precondition(!snap.sameTerminal(as:switched))
    let before = UUID(),after = UUID()
    var wake = WakeState.checking(before)
    precondition(wake.paused)
    wake = .sleeping
    precondition(!wake.finish(before) && wake.paused)
    wake = .checking(after)
    precondition(!wake.finish(before) && wake.finish(after) && !wake.paused && !wake.finish(after))
    let verified = try await fake.verifyAfterWake(snap,folder:a)
    precondition(verified.sameTerminal(as:snap))
    for (previous,folder) in [(switched,a),(snap,b)] {
        do {
            _ = try await fake.verifyAfterWake(previous,folder:folder)
            fatalError("wake accepted a replacement")
        } catch is Failure {}
    }
    let order = OSAllocatedUnfairLock(initialState:0)
    let localRex = Rex { args in
        switch args {
        case ["api","call","server.status"]: return Data(#"{"host_id":"test"}"#.utf8)
        case ["hosts","--json"]: return Data(#"{"hosts":[]}"#.utf8)
        case ["ls","--json"]: return Data(#"{"sessions":[{"session_id":"s","label":"Local"}]}"#.utf8)
        case ["block","ls","-s","s","--json"]:
            let ids = [["a"],["b","a"],["a","a"],["b"]][order.withLock{$0}]
            return try JSONSerialization.data(withJSONObject:["blocks":ids.map {
                ["block_id":$0,"creator_name":"com.superlogical.terminal","host_id":"test"]
            }])
        default:
            guard args.starts(with:["block","call","-b","a","list_dir"]) else {fatalError("unexpected request")}
            return Data(#"{"status":"ok","truncated":false,"entries":[]}"#.utf8)
        }
    }
    let setup = try await localRex.setupTarget(root,remote:nil)
    order.withLock{$0 = 1}
    let openedTarget = try await localRex.setupTarget(root,remote:nil,expected:setup)
    let initialTerminal = try await localRex.connectWorkspace()
    precondition(setup.block == "a" && openedTarget.block == initialTerminal.block)
    print("PASS local setup / terminal reordered before opening workspace")
    let guide = Rex(transport:localRex.transport)
    var choices = LocalTerminalChoices()
    let options = try await guide.localOptions()
    choices.refresh(options,preferred:nil)
    precondition(options.map(\.block) == ["b","a"] && choices.selected == nil)
    choices.refresh(options,preferred:initialTerminal)
    precondition(choices.block == "a")
    choices.block = "b"
    try await guide.selectLocalTerminal(choices.selected!)
    let chosen = try await guide.connect()
    let unchangedTerminal = try await localRex.connect()
    precondition(chosen.block == "b" && unchangedTerminal.block == "a")
    order.withLock{$0 = 0}
    choices.refresh(try await guide.localOptions(),preferred:initialTerminal)
    precondition(choices.selected == nil)
    do {try await guide.selectLocalTerminal(chosen);fatalError()} catch is Failure {}
    order.withLock{$0 = 2}
    do {_ = try await guide.localOptions();fatalError()} catch is Failure {}
    order.withLock{$0 = 1}
    print("PASS local terminal selection / cancellation isolation / stale and duplicate IDs")
    let pins = Notebook(url:dir.appendingPathComponent("local-pins.sqlite"))
    let first = try pins.library(.add(root.path)).current!
    let second = try pins.library(.create(first.space,"second")).current!
    let otherSpace = try pins.library(.add(dir.path)).current!
    let boundLocal = try await localRex.connectWorkspace(store:pins,session:first,opening:setup)
    let reopenedPins = Notebook(url:pins.url)
    let restarted = Rex(transport:localRex.transport)
    let restoredTerminal = try await restarted.connectWorkspace(store:reopenedPins,session:second)
    precondition(restoredTerminal.block == "a" && boundLocal.sameTerminal(as:restoredTerminal))
    func openB(_ path:String) -> SetupTarget {
        SetupTarget(root:URL(fileURLWithPath:path),remote:nil,host:chosen.host,session:chosen.session,block:chosen.block)
    }
    let alternate = try await restarted.connectWorkspace(store:reopenedPins,session:otherSpace,opening:openB(otherSpace.path))
    let returned = try await restarted.connectWorkspace(store:reopenedPins,session:first)
    precondition(alternate.block == "b" && returned.block == "a")
    order.withLock{$0 = 3}
    do {
        _ = try await Rex(transport:localRex.transport).connectWorkspace(store:reopenedPins,session:first)
        fatalError("closed terminal on relaunch")
    } catch is Failure {}
    let retained = try pins.localTerminal(first)
    precondition(retained?.block == "a")
    let active = try reopenedPins.library(.add(first.path)).current!
    let replaced = try await restarted.connectWorkspace(store:pins,session:active,opening:openB(active.path))
    order.withLock{$0 = 0}
    do {_ = try await restarted.connectWorkspace(store:pins,session:active);fatalError("refresh silently replaced b")} catch is Failure {}
    let persisted = try reopenedPins.localTerminal(active)
    precondition(persisted?.block == "b")
    order.withLock{$0 = 1}
    let recovered = try await restarted.connectWorkspace(store:pins,session:active)
    precondition(recovered.sameTerminal(as:chosen))
    print("PASS reopen existing workspace / retain selected terminal through failed refresh and reconnect")
    let sameSpace = try reopenedPins.localTerminal(second)
    precondition(replaced.block == "b" && sameSpace?.block == "b")
    print("PASS local terminal / restart / shared sessions / separate spaces / closed block / explicit rebind")
    order.withLock{$0 = 1}
    let reordered = try await localRex.connectWorkspace()
    precondition(initialTerminal.block == "a" && reordered.sameTerminal(as:initialTerminal))
    for index in [2,3] {
        order.withLock{$0 = index}
        do {_ = try await localRex.connectWorkspace();fatalError("automatic refresh switched terminal")} catch is Failure {}
        do {_ = try await localRex.connect();fatalError("missing or ambiguous block")} catch is Failure {}
    }
    try await localRex.selectLocalTerminal(chosen)
    let refreshed = try await localRex.connectWorkspace()
    precondition(refreshed.block == "b")
    print("PASS local workspace / pinned terminal / reorder / duplicate / missing / explicit refresh")
    let disconnected = Rex {args in
        precondition(args == ["api","call","server.status"])
        throw Failure("offline")
    }
    do {
        _ = try await disconnected.verifyAfterWake(snap,folder:nil)
        fatalError("wake accepted offline server")
    } catch is Failure {}
    print("PASS wake / repeated sleep / stale completion / same terminal / changed host and block / offline")
    let summarySession = try store.library(.select(remote.current!.id)).current!
    let base = try store.history(a.key,session:summarySession).current!
    let parent = try store.history(a.key,.append(base,"hidden parent","memo"),session:summarySession).current!
    let split = try store.history(a.key,.fork(parent,parent.head,"質問"),session:summarySession).current!
    let one = try store.history(a.key,.append(split,"fixture-prompt","memo"),session:summarySession).current!
    let state = try store.history(a.key,.append(one,"excluded","memo"),session:summarySession)
    let source = state.current!
    let summary = MergeSummary(rex:fake,connection:snap,root:root,folder:a,notebook:store,session:summarySession)
    let prompt = try MergeSummary.prompt(state.messages,source:source,selected:[one.head])
    precondition(!prompt.contains("hidden parent") && !prompt.contains("excluded"))
    for agent in Harness.allCases {
        let reply = try await summary.generate(agent,source:source,target:parent,selected:[one.head],confirmed:prompt)
        precondition(reply == "応答")
    }
    do {
        _ = try await summary.generate(.pi,source:source,target:parent,selected:[one.head],confirmed:"different")
        fatalError("summary changed")
    } catch is Failure {}
    let specific = PiModel(["provider":"deepseek","id":"fixture"])!
    let candidate = try await summary.generate(.pi,model:specific,source:source,target:parent,selected:[one.head],confirmed:prompt)
    precondition(candidate == "指定モデル")
    do {
        _ = try await summary.generate(.pi,model:PiModel(["provider":"deepseek","id":"wrong"])!,source:source,target:parent,selected:[one.head],confirmed:prompt)
        fatalError("wrong model accepted")
    } catch let error as Failure {precondition(error.localizedDescription.contains("実行モデル"))}
    let priorChoice = try summary.previousModel(source)
    precondition(priorChoice == nil)
    print("PASS Pi summary / selected provider and model / mismatch refusal / no session override")
    let unchanged = try store.history(a.key,session:summarySession)
    precondition(unchanged.current == source && unchanged.runs.isEmpty)
    print("PASS summary selection / confirmed text / both harnesses / no auto-merge")
    precondition(snap.block == "good" && snap.host == "server-a")
    do {_ = try await fake.connectRemote(b);fatalError("server mismatch")} catch is Failure {}
    precondition(RemoteFolder.parent(of:"/work/日本語 folder") == "/work")
    precondition(RemoteFolder.parent(of:"/work") == nil && RemoteFolder.parent(of:"/work/../tmp") == nil)
    var browseFolder = a
    browseFolder.terminal = .init(session:snap.session,block:snap.block)
    let directories = try await fake.workspaceDirectories(browseFolder)
    precondition(directories == ["資料 folder"])
    browseFolder.terminal = .init(session:snap.session,block:"closed")
    do {_ = try await fake.workspaceDirectories(browseFolder);fatalError("closed block")} catch is Failure {}
    print("PASS remote folder picker / directories only / parent / closed terminal")
    let list = try await fake.remoteList(root,folder:a,block:snap.block)
    precondition(list.last?.name == sample.lastPathComponent && list.count == 2)
    let file = try await fake.remoteRead(sample,folder:a,session:snap.session,diff:false)
    precondition(file == "作業中")
    let scope = ReferenceScope(session:"fixture",branch:"review",host:snap.host,root:root.path)
    let link = Artifact.Destination(path:sample.lastPathComponent,lines:1...1)
    let opened = try await fake.diagramContent(link,root:root,folder:a,snapshot:snap,scope:scope)
    precondition(opened.body[opened.selected!] == "作業中" && !opened.diff)
    for moved in [ReferenceScope(session:"fixture",branch:"review",host:"different",root:root.path),
                  ReferenceScope(session:"fixture",branch:"review",host:snap.host,root:"/other")] {
        do {
            _ = try await fake.diagramContent(link,root:root,folder:a,snapshot:snap,scope:moved)
            fatalError("stale diagram scope")
        } catch is Failure {}
    }
    print("PASS simulated remote diagram / selected text / changed server and workspace")
    let original = QuoteSource(path:sample.lastPathComponent,diff:false,content:file)
    let stale = QuoteSource(path:sample.lastPathComponent,diff:false,content:"古い内容")
    let warnings = try await fake.checkSources([original,stale,stale],root:root,remote:a,session:snap.session,host:snap.host)
    precondition(warnings.count == 1 && warnings[0].contains("変更あり"))
    do {
        _ = try await fake.checkSources([original],root:root,remote:a,session:snap.session,host:"other")
        fatalError("wrong host")
    } catch is Failure {}
    do {
        _ = try QuoteSource(path:"../other",diff:false,content:"").file(in:root)
        fatalError("outside")
    } catch is Failure {}
    precondition(!QuoteSource(path:"A",diff:true,content:"行\r\n").matches("行\n"))
    print("PASS quote revision / host and path checks / deduplication")
    try await checkNewFileDiff(root,remote:fake,folder:a,session:snap.session)
    try await checkRelayContact(root,remote:fake,folder:a,snapshot:snap)
    try await checkRelayReplacement(root,remote:fake,folder:a,snapshot:snap)
    let models = try await fake.piModels(root:root,session:snap.session,remote:a)
    precondition(models.map(\.title) == ["deepseek / fixture"])
    let inspected = try await fake.inspectPiModel(root:root,session:snap.session,remote:a,model:models[0])
    precondition(inspected.model == models[0] && inspected.listed)
    print("PASS remote Pi inspection / selected provider / no question")
    for agent in Harness.allCases {
        let reply = try await fake.ask(agent,root:root,session:snap.session,prompt:"fixture-prompt",remote:a){_,_ in}
        precondition(reply == "応答")
        let fixtureStore = Notebook(url:dir.appendingPathComponent("steering-"+agent.rawValue+".sqlite"))
        let ledger = RunLedger(url:fixtureStore.url,id:UUID().uuidString)
        let start = try fixtureStore.history(a.key)
        _ = try fixtureStore.history(a.key,.begin(start.current!,ledger.id,"fixture",agent,snap.session,false))
        try ledger.enqueue("fixture-extra",agent:agent)
        let directed = try await fake.ask(agent,root:root,session:snap.session,prompt:"fixture-prompt-steer",remote:a,ledger:ledger){_,_ in}
        precondition(directed == "応答" && ledger.instruction?.state == .accepted)
    }
    print("PASS remote staged follow-up / both CLI receipts")
    do {
        _ = try await fake.ask(.codex,root:root,session:snap.session,prompt:"fixture-prompt",remote:b){_,_ in}
        fatalError("redirected request")
    } catch is Failure {}
    do {
        _ = try store.history(a.key,.begin(source,"bad-edit","edit",.codex,snap.session,true),session:summarySession)
        fatalError("remote shared fork edit")
    } catch is Failure {}
    let editSession = try store.library(.create(summarySession.space,"Edit")).current!
    let editFile = root.appendingPathComponent("edit.txt")
    for stale in [false,true] {
        try "old".write(to:editFile,atomically:true,encoding:.utf8)
        let ledger = RunLedger(url:store.url,id:UUID().uuidString)
        let start = try store.history(a.key,session:editSession)
        let live = try store.history(a.key,.begin(start.current!,ledger.id,"fixture",.codex,snap.session,true),session:editSession)
        let reply = try await fake.ask(.codex,root:root,session:snap.session,prompt:"fixture-prompt",remote:a,editing:true,ledger:ledger,review:{ change in
            precondition(change.remote == a && change.files.first?.original == Data("old".utf8))
            if stale {try "external".write(to:editFile,atomically:true,encoding:.utf8)}
            return true
        }) {_,_ in}
        let saved = try store.history(a.key,.finish(live.current!,ledger.id,reply,.completed),session:editSession)
        let actual = try String(contentsOf:editFile,encoding:.utf8)
        precondition(actual == (stale ? "external":"new"))
        precondition(saved.runs[live.current!.head]?.recheckFailed == stale)
        precondition(saved.runs[live.current!.head]?.decisions.first?.contains(stale ? "拒否":"今回のみ許可") == true)
    }
    for agent in [Harness.pi,.codex] {
        for mode in ["deny","stale","accept","outside"] {
            try "old".write(to:editFile,atomically:true,encoding:.utf8)
            let ledger = RunLedger(url:store.url,id:UUID().uuidString)
            let start = try store.history(a.key,session:editSession)
            let live = try store.history(a.key,.begin(start.current!,ledger.id,"fixture",agent,snap.session,true),session:editSession)
            let quote = QuoteSource(path:"edit.txt",diff:false,content:"old",selectedLines:[mode == "outside" ? 2:1])
            let reply = try await fake.ask(agent,root:root,session:snap.session,prompt:"fixture-quoted-edit",remote:a,editing:true,ledger:ledger,editSources:[quote],review:{ change in
                precondition(mode != "outside" && change.remote == a && change.presenter == agent)
                if mode == "stale" {try "external".write(to:editFile,atomically:true,encoding:.utf8)}
                return mode != "deny"
            }) {_,_ in}
            let saved = try store.history(a.key,.finish(live.current!,ledger.id,reply,.completed),session:editSession)
            let actual = try String(contentsOf:editFile,encoding:.utf8)
            precondition(actual == (mode == "accept" ? "新しい行":mode == "stale" ? "external":"old"))
            if mode == "outside" {
                precondition(saved.runs[live.current!.head]?.decisions.isEmpty == true && reply.contains("適用しませんでした"))
                continue
            }
            precondition(saved.runs[live.current!.head]?.recheckFailed == (mode == "stale"))
            precondition(reply.contains("引用元の一致を確認できず") == (mode == "stale"))
            precondition(reply.contains("変更を拒否したため") == (mode == "deny"))
            precondition(saved.runs[live.current!.head]?.decisions.first?.contains(mode == "accept" ? "今回のみ許可":"拒否") == true)
        }
        print("PASS remote "+agent.rawValue+" / selected lines / approval / transfer / readback / stale and rejected")
    }
    let absent = try await fake.remoteRead(root.appendingPathComponent("fresh.txt"),folder:a,session:snap.session,diff:false,reviewOperation:"add")
    precondition(absent == "absent")
    do {
        _ = try await fake.remoteRead(editFile,folder:a,session:snap.session,diff:false,reviewOperation:"add")
        fatalError("occupied add")
    } catch is Failure {}
    print("PASS remote file review / staged relay / accepted update / stale refusal / add collision / shared fork")
    var pinned = a
    pinned.terminal = .init(session:snap.session,block:snap.block)
    try await checkSavedThroughRex(root:root,snap:snap,remote:fake,folder:pinned)
    print("PASS remote Codex and Pi fixture exchange / wrong-host refusal")
    print("PASS simulated remote routing / identity mismatch / local separation / POSIX staging")
}

private let simulatedCLI = #"""
set -eu
follow_up() {
    IFS= read -r -t 8 extra || exit 1
    case "$extra" in *fixture-extra*) ;; *) exit 1 ;; esac
    id=$(printf '%s' "$extra" | sed -E 's/.*"id":"([^"]+)".*/\1/')
    if test "$1" = codex; then
        case "$extra" in *'"expectedTurnId":"remote-turn"'*) ;; *) exit 1 ;; esac
        printf '{"id":"%s","result":{"turnId":"remote-turn"}}\n' "$id"
    else
        case "$extra" in *'"type":"steer"'*) ;; *) exit 1 ;; esac
        printf '{"id":"%s","type":"response","command":"steer","success":true,"data":{"disposition":"queued"}}\n' "$id"
    fi
}
IFS= read -r handshake
if test "$1" = codex; then
    printf '%s\n' '{"id":1,"result":{"userAgent":"fixture"}}'
    IFS= read -r initialized
    IFS= read -r start
    case "$start" in *on-request*)
        printf '{"id":2,"result":{"thread":{"id":"remote-thread"},"sandbox":{"type":"readOnly","networkAccess":false},"cwd":"%s","approvalPolicy":"on-request","approvalsReviewer":"user"}}\n' "$PWD"
        IFS= read -r question
        printf '%s\n' '{"id":3,"result":{"turn":{"id":"T"}}}' \
          '{"method":"item/started","params":{"threadId":"remote-thread","turnId":"T","item":{"type":"fileChange","id":"I","changes":[{"path":"edit.txt","kind":{"type":"update"},"diff":"-old\n+new"}]}}}' \
          '{"id":8,"method":"item/fileChange/requestApproval","params":{"threadId":"remote-thread","turnId":"T","itemId":"I"}}'
        IFS= read -r -t 20 decision
        case "$decision" in *'"accept"'*) printf new > edit.txt ;; *'"decline"'*) ;; *) exit 1 ;; esac
        printf '%s\n' '{"method":"item/agentMessage/delta","params":{"threadId":"remote-thread","delta":"done"}}' \
          '{"method":"turn/completed","params":{"threadId":"remote-thread","turn":{"status":"completed"}}}'
        exit 0 ;;
    esac
    printf '{"id":2,"result":{"thread":{"id":"remote-thread"},"sandbox":{"type":"readOnly"},"cwd":"%s","approvalPolicy":"never"}}\n' "$PWD"
    IFS= read -r question
    case "$question" in
        *fixture-quoted-edit*)
            printf '%s\n' '{"method":"item/agentMessage/delta","params":{"threadId":"remote-thread","delta":"```takt-edit\n{\"path\":\"edit.txt\",\"line\":1,\"before\":[\"old\"],\"after\":[\"新しい行\"]}\n```"}}' ;;
        *fixture-prompt-verify*)
            printf '%s\n' '{"id":3,"result":{"turn":{"id":"T"}}}' '{"method":"item/started","params":{"threadId":"remote-thread","turnId":"T","item":{"type":"commandExecution","id":"verify","status":"inProgress","command":"check edit.txt"}}}'
            if test "$(cat ./edit.txt)" = '新しい行'; then code=0; else code=1; fi
            printf '{"method":"item/completed","params":{"threadId":"remote-thread","turnId":"T","item":{"type":"commandExecution","id":"verify","status":"completed","exitCode":%d}}}\n' "$code"
            cat ./preview.json ;;
        *fixture-prompt-diagram*fixtureValue*) cat ./diagram.json ;;
        *fixture-prompt-diagram*) exit 1 ;;
        *fixture-prompt*)
            printf '%s\n' '{"method":"item/agentMessage/delta","params":{"threadId":"remote-thread","delta":"応答"}}'
            ;;
        *) exit 1 ;;
    esac
    case "$question" in *fixture-prompt-steer*)
        printf '%s\n' '{"id":3,"result":{"turn":{"id":"remote-turn"}}}'
        follow_up codex ;;
    esac
    sleep 0.3
    printf '%s\n' '{"method":"turn/completed","params":{"threadId":"remote-thread","turn":{"status":"completed"}}}'
else
    if test "$#" = 5; then
        test "$2" = --provider && test "$3" = deepseek && test "$4" = --model || exit 1
        printf '%s\n' '{"type":"response","id":"takt","command":"get_state","success":true,"data":{"model":{"provider":"deepseek","id":"fixture"}}}'
        IFS= read -r -t 10 question || exit 1
        case "$question" in
        *get_available_models*)
            printf '%s\n' '{"type":"response","id":"models","command":"get_available_models","success":true,"data":{"models":[{"provider":"deepseek","id":"fixture"}]}}'
            exit 0 ;;
        esac
        test "$5" = fixture || exit 1
        printf '%s\n' '{"type":"message_update","assistantMessageEvent":{"type":"text_delta","delta":"指定モデル"}}' '{"type":"agent_settled","aborted":false}'
        exit 0
    fi
    printf '%s\n' '{"type":"response","id":"takt","command":"get_state","success":true,"data":{}}'
    IFS= read -r question
    case "$question" in
        *fixture-quoted-edit*)
            printf '%s\n' '{"type":"message_update","assistantMessageEvent":{"type":"text_delta","delta":"```takt-edit\n{\"path\":\"edit.txt\",\"line\":1,\"before\":[\"old\"],\"after\":[\"新しい行\"]}\n```"}}' '{"type":"agent_settled","aborted":false}'
            exit 0 ;;
        *get_available_models*)
            printf '%s\n' '{"type":"response","id":"models","command":"get_available_models","success":true,"data":{"models":[{"provider":"deepseek","id":"fixture"}]}}'
            exit 0 ;;
        *fixture-prompt*) ;;
        *) exit 1 ;;
    esac
    printf '%s\n' '{"type":"message_update","assistantMessageEvent":{"type":"text_delta","delta":"応答"}}'
    case "$question" in *fixture-prompt-steer*) follow_up pi ;; esac
    printf '%s\n' '{"type":"agent_settled","aborted":false}'
fi
"""#

private func checkNewFileDiff(_ root:URL,remote:Rex,folder:RemoteFolder,session:String) async throws {
    func git(_ args:[String]) throws {
        let task = Process()
        task.executableURL = URL(fileURLWithPath:"/usr/bin/git")
        task.arguments = ["-C",root.path,"-c","user.name=Fixture","-c","user.email=fixture@localhost","-c","core.hooksPath=/dev/null","-c","commit.gpgSign=false"]+args
        task.environment = ["PATH":"/usr/bin:/bin","GIT_CONFIG_GLOBAL":"/dev/null","GIT_CONFIG_NOSYSTEM":"1"]
        try task.run()
        task.waitUntilExit()
        precondition(task.terminationStatus == 0)
    }
    let local = Rex { args in
        guard let i = args.firstIndex(of:"--"),args[i+1]=="/bin/sh" else {throw Failure("transport")}
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath:"/bin/sh")
        proc.arguments = Array(args.dropFirst(i+2))
        try proc.run()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {throw Failure("diff shell")}
        return Data()
    }
    try git(["init","-q"])
    let file = root.appendingPathComponent("-新規 'a b'.txt")
    try "一行目\n二行目\n".write(to:file,atomically:true,encoding:.utf8)
    let untracked = try await local.diff(file,root:root,session:session)
    let other = try await remote.remoteRead(file,folder:folder,session:session,diff:true)
    precondition(other == untracked && PatchRow.caption(other) == "新規 · 未追跡")
    let identity = try await remote.connectRemote(folder)
    var selected = FileReferences()
    try selected.toggle(file.lastPathComponent)
    try selected.toggle("日本語 file.txt")
    let texts = try await remote.fileQuotes(selected,mode:.code,root:root,remote:folder,expected:identity)
    let patches = try await remote.fileQuotes(selected,mode:.diff,root:root,remote:folder,expected:identity)
    precondition(texts.map{$0.source!.path} == selected.paths && texts[1].text.hasSuffix("作業中"))
    precondition(patches.count == 2 && patches[0].source!.diff && patches[0].text.hasSuffix(other))
    let verified = try await remote.checkSources((texts+patches).compactMap(\.source),root:root,remote:folder,session:session,host:identity.host)
    precondition(verified.isEmpty)
    let switched = Snapshot(host:identity.host,sessions:identity.sessions,session:session,block:"changed",remoteCount:0)
    do {
        _ = try await remote.fileQuotes(selected,mode:.code,root:root,remote:folder,expected:switched)
        fatalError("terminal changed")
    } catch is Failure {}
    try selected.toggle("large.swift")
    try String(repeating:"日",count:27000).write(to:root.appendingPathComponent("large.swift"),atomically:true,encoding:.utf8)
    do {
        _ = try await remote.fileQuotes(selected,mode:.code,root:root,remote:folder,expected:identity)
        fatalError("partial bulk quote")
    } catch is Failure {}
    print("PASS multi-file code and Diff / remote transport / digest / terminal / byte limit")
    let rows = PatchRow.parse(other)
    precondition(rows.count == 3 && rows[2].right?.number == 2 && rows[1].left == nil && !other.contains(root.path))
    try "*.txt\n".write(to:root.appendingPathComponent(".gitignore"),atomically:true,encoding:.utf8)
    let ignored = try await remote.remoteRead(file,folder:folder,session:session,diff:true)
    precondition(ignored.hasPrefix("Git の除外対象") && !ignored.contains("一行目"))
    try git(["add","-f","--",file.lastPathComponent])
    let initial = try await local.diff(file,root:root,session:session)
    precondition(initial.hasPrefix("初回コミット前") && initial.contains("+二行目"))
    try git(["config","user.name","Fixture"])
    try git(["config","user.email","fixture@localhost"])
    let firstTarget = CommitTarget(root:root,folder:folder,host:identity.host,session:identity.session,block:identity.block)
    let firstReview = try await remote.reviewCommit(firstTarget)
    precondition(firstReview.baseLabel(staging:false) == "初回コミット" && firstReview.patch.contains("+二行目"))
    _ = try await remote.applyCommit(firstReview,target:firstTarget,message:"fixture")
    let replayFirst = try? await remote.applyCommit(firstReview,target:firstTarget,message:"duplicate")
    precondition(replayFirst == nil)
    print("PASS first commit / empty tree / remote transport / replay refused")
    let unchanged = try await local.diff(file,root:root,session:session)
    precondition(unchanged == "HEAD との差分はありません。")
    try "変更\n".write(to:file,atomically:true,encoding:.utf8)
    let notebook = Notebook(url:root.deletingLastPathComponent().appendingPathComponent("alt.sqlite"))
    let start = try notebook.history(root.path).current!
    let main = try notebook.history(root.path,.append(start,"fixture","memo")).current!
    let child = try notebook.history(root.path,.fork(main,main.head,"alt")).current!
    do {_ = try notebook.history(root.path,.begin(child,"before","edit",.codex,"s",true));fatalError("ordinary fork edit")} catch is Failure {}
    let tree = Alternative(id:UUID().uuidString,host:"test",workspace:root.path,branch:child.id)
    let gitTransport = Rex { args in
        guard let i = args.firstIndex(of:"--"),args[i+1]=="/usr/bin/git" else {throw Failure("transport")}
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath:"/usr/bin/git")
        proc.arguments = Array(args.dropFirst(i+2))
        try proc.run()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {throw Failure("worktree")}
        return Data()
    }
    if CommandLine.arguments.contains("--live-worktree") {
        let live = Rex()
        let snapshot = try await live.connect()
        let plan = Alternative(id:UUID().uuidString,host:snapshot.host,workspace:root.path,branch:child.id)
        try await live.createAlternative(plan,session:snapshot.session)
        let contents = try await live.text(plan.destination.appendingPathComponent(file.lastPathComponent),root:plan.destination)
        precondition(contents == "一行目\n二行目\n")
        print("PASS Mac Rex worktree creation and readback")
    }
    try await gitTransport.addWorktree(tree,session:"s")
    let separate = try String(contentsOf:tree.destination.appendingPathComponent(file.lastPathComponent),encoding:.utf8)
    precondition(separate == "一行目\n二行目\n")
    let scopedSession = try notebook.library(.add(root.path)).current!
    var reader = ReaderState(host:"test",path:file.lastPathComponent,diff:false,visible:false,changesOnly:true,expanded:[],
                             selection:NSRange(location:0,length:1),digest:QuoteSource(path:file.lastPathComponent,diff:false,content:separate).digest,x:5,y:10)
    try notebook.saveReader(reader,session:scopedSession,branch:child.id)
    let sharedReader = try notebook.readerState(scopedSession,host:"test",branch:child.id)
    precondition(sharedReader == reader)
    _ = try notebook.history(root.path,.isolate(child,tree))
    let noLeak = try notebook.readerState(scopedSession,host:"test",branch:child.id,worktree:tree.id)
    precondition(noLeak == nil)
    reader.worktree = tree.id
    try notebook.saveReader(reader,session:scopedSession,branch:child.id)
    try notebook.saveReader(sharedReader!,session:scopedSession,branch:child.id)
    let restored = try Notebook(url:notebook.url).readerState(scopedSession,host:"test",branch:child.id,worktree:tree.id)
    let wrongTree = try notebook.readerState(scopedSession,host:"test",branch:child.id,worktree:UUID().uuidString)
    let sharedAgain = try notebook.readerState(scopedSession,host:"test",branch:child.id)
    precondition(restored == reader && wrongTree == nil && sharedAgain == nil)
    print("PASS isolated reader / shared selection rejected / stale save / reopen")
    let reopened = try notebook.history(root.path)
    precondition(reopened.alternative == tree)
    do {try tree.validate(host:"wrong",workspace:root.path);fatalError("host mismatch")} catch is Failure {}
    _ = try notebook.history(root.path,.begin(child,"after","edit",.codex,"s",true))
    let original = try notebook.history(root.path,.select(main.id))
    precondition(original.alternative == nil)
    print("PASS detached worktree / isolation / reopen / ordinary fork refusal")
    let modified = try await remote.remoteRead(file,folder:folder,session:session,diff:true)
    precondition(modified.contains("-一行目") && modified.contains("+変更"))
    let changes = try await local.changes(root:root,folder:nil,session:session)
    let mirror = try await remote.changes(root:root,folder:folder,session:session)
    precondition(changes == mirror && mirror.contains{$0.path == file.lastPathComponent && $0.label == "変更"})
    try FileManager.default.removeItem(at:file)
    let deleted = try await remote.changes(root:root,folder:folder,session:session)
    precondition(deleted.contains{$0.path == file.lastPathComponent && $0.removed})
    let gone = try await remote.remoteRead(file,folder:folder,session:session,diff:true)
    let localGone = try await local.diff(file,root:root,session:session)
    precondition(gone == localGone && gone.contains("-一行目") && PatchRow.parse(gone).last?.left?.number == 2)
    let scoped = try GitChange.parse(Data("sub/\0 M sub/A.swift\0?? sub/key.pem\0 D outside.swift\0".utf8))
    precondition(scoped.map(\.path) == ["A.swift"])
    try git(["config","user.name","Fixture"])
    try git(["config","user.email","fixture@localhost"])
    try git(["add","-u"])
    let snap = try await remote.connectRemote(folder)
    let target = CommitTarget(root:root,folder:folder,host:snap.host,session:snap.session,block:snap.block)
    let review = try await remote.reviewCommit(target)
    precondition(review.files == [file.lastPathComponent] && review.patch.contains("-一行目"))
    let newFile = root.appendingPathComponent("sample.txt")
    try "stage".write(to:newFile,atomically:true,encoding:.utf8)
    try git(["add","-f","sample.txt"])
    do {_ = try await remote.applyCommit(review,target:target,message:"stale");fatalError("changed index")} catch {}
    let approved = try await remote.reviewCommit(target)
    try "unstaged".write(to:newFile,atomically:true,encoding:.utf8)
    let swapped = CommitTarget(root:root,folder:folder,host:snap.host,session:snap.session,block:snap.block)
    do {_ = try await remote.applyCommit(approved,target:swapped,message:"wrong target");fatalError("target")} catch is Failure {}
    let oid = try await remote.applyCommit(approved,target:target,message:"fixture 日本語")
    precondition(oid != approved.parent)
    do {_ = try await remote.applyCommit(approved,target:target,message:"duplicate");fatalError("replay")} catch {}
    let left = try await remote.remoteRead(newFile,folder:folder,session:session,diff:true)
    precondition(left.contains("-stage") && left.contains("+unstaged"))
    let stagedFile = root.appendingPathComponent("prior.swift")
    try "prior".write(to:stagedFile,atomically:true,encoding:.utf8)
    try git(["add","prior.swift"])
    let added = root.appendingPathComponent("新規 file.swift")
    try "new".write(to:added,atomically:true,encoding:.utf8)
    let stage = CommitTarget(staging:["sample.txt",added.lastPathComponent],root:root,folder:folder,host:snap.host,session:snap.session,block:snap.block)
    let stageReview = try await remote.reviewStage(stage)
    precondition(stageReview.files.count == 2 && !stageReview.patch.contains("prior.swift"))
    let before = try await remote.reviewCommit(target)
    precondition(before.files == ["prior.swift"])
    try "later".write(to:newFile,atomically:true,encoding:.utf8)
    do {try await remote.applyStage(stageReview,target:stage);fatalError("changed content")} catch is Failure {}
    let corrected = try await remote.reviewStage(stage)
    try await remote.applyStage(corrected,target:stage)
    let after = try await remote.reviewCommit(target)
    precondition(Set(after.files) == Set(["prior.swift","sample.txt",added.lastPathComponent]))
    precondition(after.patch.contains("+later"))
    do {try await remote.applyStage(corrected,target:stage);fatalError("repeat")} catch is Failure {}
    precondition(TaktIntent.local("ステージして") == .stageReview)
    print("PASS multi-file stage / preserve index / changed file / replay / Japanese path")
    try git(["add","-f",".gitignore"])
    do {_ = try await remote.reviewCommit(target);fatalError("protected file")} catch is Failure {}
    precondition(TaktIntent.local("コミットして") == .commitReview)
    precondition(CommitMessage.appending(" コミットして ",to:"修正",finalized:true) == "修正\nコミットして")
    precondition(CommitMessage.appending("未確定",to:"修正",finalized:false) == nil)
    precondition(CommitMessage.appending(" ",to:"修正",finalized:true) == nil)
    precondition(CommitMessage.appending("追記",to:String(repeating:"a",count:4091),finalized:true) == nil)
    precondition(CommitMessage.validated("a\0b") == nil)
    precondition(BranchSpeech.title.draft(" 比較\n検証 ",finalized:true) == "比較 検証")
    precondition(BranchSpeech.title.draft(String(repeating:"話",count:501),finalized:true) == nil)
    precondition(BranchSpeech.title.draft("別案",finalized:true,appendTo:"元") == nil)
    precondition(BranchSpeech.conclusion.draft("合流して",finalized:true,appendTo:"元\n") == "元\n合流して")
    precondition(BranchSpeech.conclusion.draft("案",finalized:false,appendTo:"元") == nil)
    precondition(BranchSpeech.conclusion.draft("  ",finalized:true) == nil)
    print("PASS voice fork title / merge draft / literal operation / partial refusal")
    print("PASS dictated commit draft / literal text / partial / blank / byte limit")
    print("PASS staged commit / changed index / one-time update / unstaged preservation")
    print("PASS Git status / deleted file / workspace scope / protected paths")
    print("PASS local and remote Git scripts / untracked / ignored / unborn / tracked")
}

@discardableResult private func fixtureGit(_ root:URL,_ args:[String]) throws -> String {
    let task = Process(),pipe = Pipe()
    task.executableURL = URL(fileURLWithPath:"/usr/bin/git")
    task.arguments = ["-C",root.path]+args
    task.environment = ["PATH":"/usr/bin:/bin","GIT_CONFIG_GLOBAL":"/dev/null","GIT_CONFIG_NOSYSTEM":"1"]
    task.standardOutput = pipe
    try task.run()
    let output = pipe.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else {throw Failure("fixture git")}
    return String(decoding:output,as:UTF8.self).trimmingCharacters(in:.newlines)
}

private func initializeFixtureGit(_ root:URL)throws {
    try fixtureGit(root,["init","-q"])
    try fixtureGit(root,["config","user.name","Fixture"])
    try fixtureGit(root,["config","user.email","fixture@localhost"])
}

func checkLiveGit(_ dir:URL) async throws {
    let root = dir.appendingPathComponent("Git 日本語 fixture",isDirectory:true)
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
    @discardableResult func git(_ args:[String]) throws -> String {try fixtureGit(root,args)}
    try initializeFixtureGit(root)
    let initial = CommandLine.arguments.contains("--initial")
    if !initial {try git(["commit","--allow-empty","-qm","baseline"])}
    let parent = initial ? "" : try git(["rev-parse","HEAD"])
    let name = "日本語 '選択'.swift"
    let path = root.appendingPathComponent(name)
    try "approved\n".write(to:path,atomically:true,encoding:.utf8)
    try "unselected\n".write(to:root.appendingPathComponent("other.swift"),atomically:true,encoding:.utf8)
    let live = Rex()
    let snap = try await live.connect()
    let staging = CommitTarget(staging:[name],root:root,folder:nil,host:snap.host,session:snap.session,block:snap.block)
    let target = CommitTarget(root:root,folder:nil,host:snap.host,session:snap.session,block:snap.block)
    FileHandle.standardError.write(Data("live reviewStage\n".utf8))
    let review = try await live.reviewStage(staging)
    let initialIndex = try git(["ls-files"])
    precondition(review.files == [name] && initialIndex.isEmpty && (review.baseLabel(staging:true) == "初回コミット") == initial)
    FileHandle.standardError.write(Data("live applyStage\n".utf8))
    try await live.applyStage(review,target:staging)
    let staged = try git(["show",":"+name])
    precondition(staged == "approved")
    print("PASS live Rex stage / selected paths / no staging in preview")
    try "newer\n".write(to:path,atomically:true,encoding:.utf8)
    FileHandle.standardError.write(Data("live reviewCommit\n".utf8))
    let approved = try await live.reviewCommit(target)
    precondition(approved.files == [name] && (initial ? approved.baseLabel(staging:false) == "初回コミット" : approved.parent == parent) && !approved.patch.contains("newer"))
    let message = "変更の確認 'fixture' $HOME"
    FileHandle.standardError.write(Data("live applyCommit\n".utf8))
    let oid = try await live.applyCommit(approved,target:target,message:message)
    let replay = try? await live.applyCommit(approved,target:target,message:"duplicate")
    precondition(replay == nil)
    let actual = try git(["rev-parse","HEAD"])
    let previous = try git(["log","-1","--format=%P"])
    let count = try git(["rev-list","--count","HEAD"])
    let subject = try git(["log","-1","--format=%s"])
    let committed = try git(["show","HEAD:"+name])
    let tracked = try git(["ls-tree","--name-only","HEAD"])
    let current = try String(contentsOf:path,encoding:.utf8)
    precondition(actual == oid && previous == parent && count == (initial ? "1":"2") && subject == message)
    precondition(committed == "approved" && current == "newer\n" && !tracked.contains("other.swift"))
    let renewed = try await live.connect()
    precondition(renewed.sameTerminal(as:snap))
    let files = try await live.list(root,root:root,block:renewed.block)
    let edits = try await live.changes(root:root,folder:nil,session:renewed.session)
    let diff = try await live.diff(path,root:root,session:renewed.session)
    let text = try await live.text(path,root:root)
    precondition(files.contains{$0.name == name} && edits.contains{$0.path == name})
    precondition(edits.contains{$0.path == "other.swift"} && diff.contains("+newer") && text == current)
    var quotedFiles = FileReferences()
    try quotedFiles.toggle(name)
    try quotedFiles.toggle("other.swift")
    let codeItems = try await live.fileQuotes(quotedFiles,mode:.code,root:root,remote:nil,expected:renewed)
    let diffItems = try await live.fileQuotes(quotedFiles,mode:.diff,root:root,remote:nil,expected:renewed)
    precondition(codeItems.count == 2 && codeItems[0].text.hasSuffix(current))
    precondition(diffItems.count == 2 && diffItems[0].text.hasSuffix(diff))
    let linked = "前置き\n🎵 選択開始\n選択終了\n後続\n"
    try linked.write(to:path,atomically:true,encoding:.utf8)
    let json = #"{"schemaVersion":1,"type":"artifact","id":"d","title":"図","format":"diagram","content":{"nodes":[{"id":"a","label":"処理","file":"\#(name)","line":2,"endLine":3}],"edges":[]},"actions":[{"kind":"openFile","label":"開く","target":"a"},{"kind":"highlight","label":"範囲","target":"a"},{"kind":"presentDiff","label":"変更","target":"a"}]}"#
    let diagram = Artifact.decode(json)!
    let scope = ReferenceScope(session:"fixture",branch:"main",host:renewed.host,root:root.path)
    for action in diagram.actions! {
        let link = diagram.destination(action)!
        let result = try await live.diagramContent(link,root:root,folder:nil,snapshot:renewed,scope:scope)
        precondition(result.file.path == path.path && result.diff == link.diff)
        switch action.kind {
        case "openFile":precondition(result.body == linked && result.selected == nil)
        case "highlight":precondition(result.body[result.selected!] == "🎵 選択開始\n選択終了")
        case "presentDiff":precondition(result.body.contains("-approved") && result.body.contains("+選択終了") && result.selected == nil)
        default:fatalError("unexpected link")
        }
    }
    var moving = diagram.destination(diagram.actions![1])!
    moving.excerpt = "🎵 選択開始\n選択終了"
    try ("追加\n"+linked).write(to:path,atomically:true,encoding:.utf8)
    let shifted = try await live.diagramContent(moving,root:root,folder:nil,snapshot:renewed,scope:scope)
    precondition(shifted.body[shifted.selected!] == moving.excerpt! && shifted.body[..<shifted.selected!.lowerBound] == "追加\n前置き\n")
    print("PASS live Rex diagram relocation / inserted line")
    try current.write(to:path,atomically:true,encoding:.utf8)
    let stale = diagram.destination(diagram.actions![1])!
    do {
        _ = try await live.diagramContent(stale,root:root,folder:nil,snapshot:renewed,scope:scope)
        fatalError("missing lines")
    } catch let failure as Failure {precondition(failure.localizedDescription.contains("指定行"))}
    print("PASS live Rex diagram / file / Unicode range / Diff / stale lines")
    print("PASS live Rex multi-file code and Diff")
    print("PASS live Rex post-edit / terminal identity / list / status / diff / fresh contents")
    print("PASS live Rex commit / exact parent and message / replay refusal / unstaged edits preserved")
}

func checkRexWorkflow() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    defer {try? fm.removeItem(at:root)}
    let cli = root.appendingPathComponent("fixture")
    let script = """
    #!/bin/bash
    case "$1" in app-server) set -- codex ;; --mode) set -- pi ;; *) exit 2 ;; esac
    """ + "\n" + simulatedCLI
    try script.write(to:cli,atomically:true,encoding:.utf8)
    try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:cli.path)
    let skill = try String(contentsOfFile:"Skills/takt-artifact/SKILL.md",encoding:.utf8)
    let graph = VisualReply(skill).items[0]
    let answer = "説明\n```takt-artifact\n" + (try graph.visualJSON()) + "\n```"
    var delta = try JSONSerialization.data(withJSONObject:["method":"item/agentMessage/delta",
        "params":["threadId":"remote-thread","delta":answer]])
    delta.append(10)
    try delta.write(to:root.appendingPathComponent("diagram.json"))
    let file = root.appendingPathComponent("Example.swift")
    let source = "// Example\nlet fixtureValue = 42\n"
    try source.write(to:file,atomically:true,encoding:.utf8)
    let rex = Rex(fixtureHarness:cli)
    let snap = try await rex.connectWorkspace()
    let text = try await rex.text(file,root:root)
    let quote = CodeQuote.make(path:file.lastPathComponent,text:text,range:text.range(of:"let fixtureValue = 42")!,diff:false)
    let db = Notebook(url:root.appendingPathComponent("history.sqlite"))
    let session = try db.library(.add(root.path)).current!
    func turn(_ agent:Harness,_ question:String) async throws -> History {
        let ledger = RunLedger(url:db.url,id:UUID().uuidString)
        let current = try db.history(root.path,session:session).current!
        let start = try db.history(root.path,.begin(current,ledger.id,question,agent,snap.session,false),session:session)
        let reply = try await rex.ask(agent,root:root,session:snap.session,prompt:question,ledger:ledger){_,_ in}
        return try db.history(root.path,.finish(start.current!,ledger.id,reply,.completed),session:session)
    }
    let main = try await turn(.codex,"fixture-prompt-diagram\n"+quote)
    let parent = main.current!
    guard let item = VisualReply(main.messages.last!.body).items.first else {throw Failure("図解なし")}
    var state = ReaderState(host:snap.host,path:"",diff:false,visible:false,changesOnly:false,expanded:[],selection:nil,digest:nil,x:0,y:0)
    state.visual = .init(message:parent.head,artifact:item.id)
    try db.saveReader(state,session:session,branch:parent.id)
    _ = try db.history(root.path,.fork(parent,parent.head,"補足"),session:session)
    let child = try await turn(.pi,"fixture-prompt 補足")
    precondition(child.messages.last?.body == "応答")
    let merged = try db.history(root.path,.merge(child.current!,parent,"確認済み"),session:session)
    let pages = try db.savedPages(session,history:merged)
    let after = try await rex.text(file,root:root)
    precondition(after == source && merged.messages.count == 3 && merged.messages.last?.body == "確認済み")
    precondition(pages.entries[2]?.0 == parent.head)
    print("PASS local Rex / selected code / fixture Codex diagram / fixture Pi fork / merge / restored diagram")
    let edit = root.appendingPathComponent("edit.txt")
    try initializeFixtureGit(root)
    try "baseline".write(to:edit,atomically:true,encoding:.utf8)
    try fixtureGit(root,["add","--","edit.txt"])
    try fixtureGit(root,["commit","-qm","baseline"])
    try "old".write(to:edit,atomically:true,encoding:.utf8)
    let patch = try await rex.diff(edit,root:root,session:snap.session)
    guard let added = patch.range(of:"+old"),
          let pair = PatchSelection.unifiedRows(path:"edit.txt",text:patch,range:added,rows:PatchRow.parse(patch)),
          pair.text.contains("baseline"),pair.text.contains("old"),pair.lines == [1] else {throw Failure("fixture diff")}
    let selection = QuoteSource(path:"edit.txt",diff:true,content:patch,selectedLines:pair.lines)
    let speech = "ここだけ修正"
    precondition(RequestPreset.resolve(draft:speech,sources:[selection],canEdit:true) == .selectedEdit)
    let ledger = RunLedger(url:db.url,id:UUID().uuidString)
    let prompt = "fixture-quoted-edit\n"+pair.text+"\n"+speech
    let live = try db.history(root.path,.begin(merged.current!,ledger.id,prompt,.codex,snap.session,true),session:session)
    let reply = try await rex.ask(.codex,root:root,session:snap.session,prompt:prompt,editing:true,ledger:ledger,
                                  editSources:[selection],review:{ change in
        guard change.presenter == .codex,change.item == "codex-edit",change.files.first?.id == "edit.txt",
              change.files.first?.original == Data("old".utf8) else {throw Failure("unexpected review")}
        return true
    }) {_,_ in}
    let finished = try db.history(root.path,.finish(live.current!,ledger.id,reply,.completed),session:session)
    let changed = try await rex.text(edit,root:root)
    precondition(changed == "新しい行" && finished.runs[live.current!.head]?.decisions.count == 1)
    print("PASS local Rex / read-only Codex fixture / selected paired Diff / one approval / readback")
    let preview = try String(contentsOfFile:"Skills/takt-artifact/references/preview.json",encoding:.utf8)
    let body = "確認結果\n```takt-artifact\n"+preview+"\n```"
    var output = try JSONSerialization.data(withJSONObject:["method":"item/agentMessage/delta",
        "params":["threadId":"remote-thread","turnId":"T","delta":body]])
    output.append(10)
    try output.write(to:root.appendingPathComponent("preview.json"))
    let check = RunLedger(url:db.url,id:UUID().uuidString)
    let testPrompt = "fixture-prompt-verify"
    let testing = try db.history(root.path,.begin(finished.current!,check.id,testPrompt,.codex,snap.session,false),session:session)
    let events = OSAllocatedUnfairLock(initialState:[ExecutionLog.Receipt]())
    let result = try await rex.ask(.codex,root:root,session:snap.session,prompt:testPrompt,ledger:check){_,log in
        events.withLock{$0 = log.receipts}
    }
    let receipts = events.withLock{$0}
    guard receipts.count == 1,receipts.first?.exit == 0,receipts.first?.status == .success,
          let visual = VisualReply(result).items.first,visual.page == 3 else {throw Failure("fixture preview or command status")}
    let final = try db.history(root.path,.finish(testing.current!,check.id,result,.completed,commands:receipts),session:session)
    state.otherVisuals = [state.visual!]
    state.visual = .init(message:final.current!.head,artifact:visual.id)
    try db.saveReader(state,session:session,branch:parent.id)
    let stage = CommitTarget(staging:["edit.txt"],root:root,folder:nil,host:snap.host,session:snap.session,block:snap.block)
    let review = try await rex.reviewStage(stage)
    precondition(review.files == ["edit.txt"] && review.patch.contains("新しい行"))
    try await rex.applyStage(review,target:stage)
    let target = CommitTarget(root:root,folder:nil,host:snap.host,session:snap.session,block:snap.block)
    let approval = try await rex.reviewCommit(target)
    precondition(approval.files == ["edit.txt"] && approval.patch.contains("新しい行"))
    let oid = try await rex.applyCommit(approval,target:target,message:"選択行を修正")
    let replay = try? await rex.applyCommit(approval,target:target,message:"duplicate")
    let actual = try fixtureGit(root,["rev-parse","HEAD"])
    let count = try fixtureGit(root,["rev-list","--count","HEAD"])
    let tracked = try fixtureGit(root,["ls-tree","--name-only","HEAD"])
    let content = try fixtureGit(root,["show","HEAD:edit.txt"])
    precondition(replay == nil && actual == oid && count == "2" && tracked == "edit.txt" && content == changed)
    print("PASS local Rex / real file assertion / command exit 0 / fixture Preview / single selected commit / replay refused")
    let reopened = Notebook(url:db.url)
    let restored = try reopened.library(.load("")).current!
    let history = try reopened.history(root.path,session:restored)
    let saved = try reopened.savedPages(restored,history:history)
    precondition(restored.id == session.id && history.current == final.current && history.branches.count == 2)
    precondition(history.runs[testing.current!.head]?.commands == receipts)
    precondition(history.terminalHistory.first?.commands == receipts && history.terminalHistory.first?.needsCommandReview == false)
    precondition(saved.active == 3 && saved.entries[2]?.0 == parent.head && saved.entries[3]?.0 == final.current!.head)
    let process = Process()
    process.executableURL = Bundle.main.executableURL
    process.arguments = ["--workflow-restart",root.lastPathComponent,session.id,parent.id,parent.head,testing.current!.head,final.current!.head]
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {throw Failure("fixture restart")}
    print("PASS local Rex / fresh process / same session and branch / receipts / diagram and active Preview")
    try await checkSavedThroughRex(root:root,snap:snap)
}

func checkWorkflowRestart(_ id:UUID) throws {
    let args = CommandLine.arguments
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(id.uuidString)
    let db = Notebook(url:root.appendingPathComponent("history.sqlite"))
    guard let session = try db.library(.load("")).current,session.id == args[3],session.path == root.path else {
        throw Failure("fixture session not restored")
    }
    let history = try db.history(root.path,session:session)
    let pages = try db.savedPages(session,history:history)
    guard history.current?.id == args[4],history.current?.head == args[7],history.branches.count == 2,
          history.messages.filter({$0.body == "確認済み"}).count == 1,
          history.runs[args[6]]?.commands.first?.status == .success,history.runs[args[6]]?.commands.first?.exit == 0,
          pages.active == 3,pages.entries[2]?.0 == args[5],pages.entries[3]?.0 == args[7] else {
        throw Failure("fixture history not restored")
    }
}

func checkTerminalChooser() async throws {
    let snapshot = Snapshot(host:"server",sessions:[],session:"session",block:"terminal",remoteCount:0)
    let folder = RemoteFolder(registration:"reg",server:"server",label:"dev",path:"/tmp/example")
    for remote in [false,true] {
        let target = remote ? folder:nil
        let calls = OSAllocatedUnfairLock(initialState:0)
        let rex = Rex { args in
            if args == ["hosts","--json"] {return Data(#"{"hosts":[{"host":{"id":"reg","label":"dev"}}]}"#.utf8)}
            if remote && args == ["api","call","server.status"] {return Data(#"{"host_id":"local"}"#.utf8)}
            if remote {precondition(args.starts(with:["-S","dev"]))}
            let c = Array(args.dropFirst(remote ? 2:0))
            switch c {
            case ["api","call","server.status"]:return Data(#"{"host_id":"server"}"#.utf8)
            case ["block","ls","-s","session","--json"]:return Data(#"{"blocks":[{"block_id":"terminal","window_id":"tab","host_id":"server","creator_name":"com.superlogical.terminal"}]}"#.utf8)
            case ["session","inspect","session","--json"]:
                let active = calls.withLock{$0} == 0 ? "other":"terminal"
                return Data(#"{"session_id":"session","active_window_id":"tab","windows":[{"window_id":"tab","focused_block_id":"\#(active)"}]}"#.utf8)
            case ["client","ls","--json"]:return Data(#"{"clients":[{"client_id":"app1","info":{"kind":"app","name":"Rex","platform":"macos"},"connection_state":"connected","session_ids":["session"]},{"client_id":"other","info":{"kind":"app","name":"Rex","platform":"macos"},"connection_state":"connected","session_ids":["other"]},{"client_id":"cli"}]}"#.utf8)
            case ["-C","app1","actions","--json"]:return Data(#"{"actions":[{"name":"session.select","args":{"properties":{"session_id":{},"window_id":{}}}}]}"#.utf8)
            case ["-C","app1","do","session.select","session_id=session","window_id=tab"]:return Data()
            case ["block","focus","-s","session","-w","tab","terminal"]:
                calls.withLock{$0 += 1}
                return Data()
            default:fatalError("unexpected terminal command")
            }
        }
        let route = try await rex.terminalRoute(snapshot,folder:target)
        precondition(route.clients.map(\.id) == ["app1"] && !route.focused)
        try await rex.showTerminal(snapshot,folder:target,route:route,client:route.clients[0])
        precondition(calls.withLock{$0} == 0)
        for _ in 0..<2 {
            try await rex.showTerminal(snapshot,folder:target,route:route,client:route.clients[0],focusPane:true)
        }
        precondition(calls.withLock{$0} == 1)
        do {
            try await rex.showTerminal(snapshot,folder:target,route:route,client:.init(id:"other",label:"Rex"))
            fatalError("wrong app")
        } catch is Failure {}
    }
    print("PASS terminal route / local and remote / session and block / unrelated client refused")
}

private func checkSavedThroughRex(root:URL,snap:Snapshot,remote:Rex? = nil,folder:RemoteFolder? = nil) async throws {
    let executable = root.appendingPathComponent("fixture-recovery")
    let script = #"""
    #!/bin/bash
    set -eu
    IFS= read -r request
    case "$1" in
      app-server)
        [[ "$request" == *initialize* ]]
        printf '%s\n' '{"id":1,"result":{"userAgent":"fixture"}}'
        IFS= read -r ready
        [[ "$ready" == *initialized* ]]
        IFS= read -r query
        [[ "$query" == *thread/read* && "$query" != *turn/start* ]]
        echo codex-read >> recovery-events
        printf '{"id":2,"result":{"thread":{"id":"fixture-thread","cwd":"%s","ephemeral":false,"turns":[{"id":"turn","status":"completed","items":[{"type":"agentMessage","text":"codex-result"}]}]}}}\n' "$PWD"
        ;;
      --mode)
        [[ "$request" == *get_state* ]]
        printf '%s\n' '{"type":"response","id":"takt","command":"get_state","success":true,"data":{"sessionId":"01961234-0000-7000-8000-000000000000","sessionFile":"fixture.jsonl","isStreaming":false,"pendingMessageCount":0}}'
        IFS= read -r query
        [[ "$query" == *get_entries* && "$query" != *prompt* ]]
        echo pi-read >> recovery-events
        printf '%s\n' '{"type":"response","id":"recover","command":"get_entries","success":true,"data":{"leafId":"end","entries":[{"type":"message","id":"ask","message":{"role":"user","content":"fixture"}},{"type":"message","id":"end","parentId":"ask","message":{"role":"assistant","stopReason":"stop","content":[{"type":"text","text":"pi-result"}]}}]}}'
        ;;
      *) exit 2 ;;
    esac
    """#
    try script.write(to:executable,atomically:true,encoding:.utf8)
    try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:executable.path)
    let key = folder?.key ?? root.path
    let rex:Rex
    if let remote,let base = remote.transport {
        rex = Rex { args in
            if args.starts(with:["-S","dev","run"]),let i = args.firstIndex(of:"--"),args[i+1] == "/bin/bash" {
                let worker = Process()
                worker.executableURL = URL(fileURLWithPath:"/bin/bash")
                worker.arguments = Array(args[(i+2)...(i+6)]) + ["/bin/bash",executable.path] + Array(args.dropFirst(i+8))
                worker.standardInput = FileHandle.nullDevice
                try worker.run()
                return Data()
            }
            if args.starts(with:["-S","dev","cp"]),args[4].hasPrefix(":/tmp/takt-rpc-") {
                let data = try String(contentsOfFile:args[3],encoding:.utf8)
                precondition(!data.contains("turn/start") && !data.contains("prompt"))
            }
            return try base(args)
        }
    } else {
        rex = Rex(fixtureHarness:executable)
        let connected = try await rex.connectWorkspace()
        precondition(connected.sameTerminal(as:snap))
    }
    let url = root.appendingPathComponent("recovery.sqlite")
    let db = Notebook(url:url)
    for agent in [Harness.codex,.pi] {
        let ledger = RunLedger(url:url,id:UUID().uuidString)
        let branch = try db.history(key).current!
        let active = try db.history(key,.begin(branch,ledger.id,"fixture",agent,snap.session,false))
        let link = HarnessLink(host:snap.host,cwd:root.path,
            thread:agent == .pi ? "01961234-0000-7000-8000-000000000000":"fixture-thread",
            turn:agent == .pi ? PiRecovery.marker("fixture",after:nil):"turn")
        try ledger.bind(link,agent:agent)
        let reopened = try Notebook(url:url).history(key)
        let run = reopened.runs[active.current!.head]!
        precondition(run.recovery == link && run.rexSession == snap.session)
        let other = Snapshot(host:snap.host,sessions:snap.sessions,session:snap.session,block:"replacement",remoteCount:0)
        do {
            _ = try await rex.recoverSaved(agent,root:root,expected:other,folder:folder,link:link)
            fatalError("replacement terminal")
        } catch is Failure {}
        let result = try await rex.recoverSaved(agent,root:root,expected:snap,folder:folder,link:link)
        precondition(result.text == (agent == .pi ? "pi-result":"codex-result"))
        let action = History.Action.recover(reopened.current!,run.id,snap.session,link,result.text,agent,result.turn)
        let done = try db.history(key,action)
        precondition(done.messages.last?.body == result.text)
        do {_ = try db.history(key,action);fatalError("recovery replay")} catch is Failure {}
    }
    let calls = try String(contentsOf:root.appendingPathComponent("recovery-events"),encoding:.utf8)
    precondition(calls == "codex-read\npi-read\n")
    print("PASS \(remote == nil ? "local":"remote fixture") Rex / Codex and Pi saved answers / wrong terminal / read only / no replay")
}

func checkLocalHarness(_ agent:Harness) async throws {
    let root = URL(fileURLWithPath:CommandLine.arguments.last!).resolvingSymlinksInPath()
    guard root.deletingLastPathComponent().path == FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path,
          root.lastPathComponent.hasPrefix("takt-\(agent == .pi ? "pi":"codex")-") else { throw Failure("fixture path") }
    let db = Notebook(url:root.appendingPathComponent("history.sqlite"))
    if CommandLine.arguments.contains("--verify-visuals") {
        let session = try db.library(.load("")).current!
        let history = try db.history(root.path,session:session)
        let pages = try db.savedPages(session,history:history)
        let stopped = history.runs.values.filter{$0.outcome == "cancelled"}
        precondition(history.runs.count == 7 && stopped.count == 1 && stopped.first?.draft == "回答の途中")
        precondition(history.messages.last?.role == "status" && history.messages.filter{$0.body == "fixture-question-7"}.count == 1)
        precondition(pages.active == 3 && pages.entries.count == 2)
        for page in [2,3] {
            let entries = VisualHistory(messages:history.messages,page:page).entries
            precondition(entries.count == 2 && entries.allSatisfy{$0.agent == agent.rawValue})
            let selected = entries[page == 3 ? 0:1]
            precondition(pages.entries[page]?.0 == selected.id.message)
            precondition(pages.entries[page]?.1.id == selected.id.artifact)
            precondition(pages.entries[page]?.1.title == (page == 3 ? "Preview 1":"図解 2"))
            for (i,entry) in entries.enumerated() {
                let saved = try VisualVersion(url:db.url,message:entry.id.message,artifact:entry.id.artifact).read()
                precondition(saved.comment == (page == 3 && i == 0 ? "余白を広げて":""))
                precondition(saved.explanation == "fixture-answer-\(i+1)")
            }
        }
        print("PASS \(agent) / fresh process / selected diagram and older preview / isolated comment")
        return
    }
    let rex = Rex(fixtureHarness:root.appendingPathComponent("launch"))
    let snap = try await rex.connectWorkspace()
    if agent == .pi,CommandLine.arguments.contains("--provider-pair") {
        let catalog = try await rex.piModels(root:root,session:snap.session,remote:nil)
        let pair = catalog.filter{$0.id == "deepseek-takt-fixture"}
        guard pair.count == 2,Set(pair.map(\.provider)) == ["ollama-cloud","deepseek"] else {
            throw Failure("Pi provider pair missing")
        }
        for provider in ["ollama-cloud","deepseek"] {
            let model = pair.first{$0.provider == provider}!
            let checked = try await rex.inspectPiModel(root:root,session:snap.session,remote:nil,model:model)
            guard checked.listed,checked.model == model else {throw Failure("Pi provider mismatch")}
            let reply = try await rex.ask(.pi,root:root,session:snap.session,prompt:"fixture-"+provider,
                                          selection:.selected(model)){_,_ in}
            guard reply == "reply-"+provider else {throw Failure("Pi provider response mismatch")}
            print("PASS local Rex / installed Pi / same model ID /",provider,"/ loopback response")
        }
        return
    }
    let session = try db.library(.add(root.path)).current!
    let skill = try String(contentsOfFile:"Skills/takt-artifact/SKILL.md",encoding:.utf8)
    let graph = try VisualReply(skill).items[0].visualJSON()
    let preview = try String(contentsOfFile:"Skills/takt-artifact/references/preview.json",encoding:.utf8)
    func block(_ json:String,_ title:String)throws -> String {
        var object = try JSONSerialization.jsonObject(with:Data(json.utf8)) as! [String:Any]
        object["title"] = title
        let data = try JSONSerialization.data(withJSONObject:object,options:.sortedKeys)
        return "\n```takt-artifact\n" + String(decoding:data,as:UTF8.self) + "\n```"
    }
    let model = PiModel(["provider":"fixture","id":"demo"])!
    var previous:HarnessLink?
    for number in 1...2 {
        let prompt = "fixture-question-\(number)"
        let blocks = try block(graph,"図解 \(number)") + block(preview,"Preview \(number)")
        let expected = "fixture-answer-\(number)" + blocks
        try expected.write(to:root.appendingPathComponent("answer-\(number)"),atomically:true,encoding:.utf8)
        let branch = try db.history(root.path,session:session).current!
        let ledger = RunLedger(url:db.url,id:UUID().uuidString)
        let active = try db.history(root.path,.begin(branch,ledger.id,prompt,agent,snap.session,false),session:session)
        let reply = try await rex.ask(agent,root:root,session:snap.session,prompt:prompt,ledger:ledger,
            saveHost:snap.host,previous:previous,selection:agent == .pi ? .selected(model):.standard){_,_ in}
        precondition(reply == expected && VisualReply(reply).items.count == 2)
        // Reopen before normal completion is written to the notebook.
        let reopened = try Notebook(url:db.url).history(root.path,session:session)
        let run = reopened.runs[active.current!.head]!
        let link = run.recovery!
        let result = try await rex.recoverSaved(agent,root:root,expected:snap,folder:nil,link:link)
        precondition(result.text == reply)
        let action = History.Action.recover(reopened.current!,run.id,snap.session,link,result.text,agent,result.turn)
        let done = try db.history(root.path,action,session:session)
        do { _ = try db.history(root.path,action,session:session);fatalError("replayed") } catch is Failure {}
        previous = try HarnessLink.latest(db.url,branch:done.current!,host:snap.host,cwd:root.path,session:snap.session,agent:agent)
        precondition(previous?.thread == link.thread)
    }
    let history = try db.history(root.path,session:session)
    let diagram = VisualHistory(messages:history.messages,page:2).entries[1].id
    let first = VisualHistory(messages:history.messages,page:3).entries[0].id
    let version = VisualVersion(url:db.url,message:first.message,artifact:first.artifact)
    _ = try version.autosave(.init(comment:"余白を広げて",radius:18),after:version.read())
    var state = ReaderState(host:snap.host,path:"",diff:false,visible:false,changesOnly:false,expanded:[],selection:nil,digest:nil,x:0,y:0)
    state.visual = .init(message:first.message,artifact:first.artifact)
    state.otherVisuals = [.init(message:diagram.message,artifact:diagram.artifact)]
    try db.saveReader(state,session:session,branch:history.current!.id)
    print("PASS local Rex / installed \(agent) / resume / saved answers / no replay")
    let file = root.appendingPathComponent("Example.swift")
    let original = "// sample\nlet value = 1\n"
    let concurrent = "// sample\nlet value = 9\n"
    let proposal = """
    ```takt-edit
    {"path":"Example.swift","line":2,"before":["let value = 1"],"after":["let value = 2"]}
    ```
    """
    let source = QuoteSource(path:"Example.swift",diff:false,content:original,selectedLines:[2])
    let outside = """
    ```takt-edit
    {"path":"Example.swift","line":1,"before":["// sample"],"after":["// unexpected"]}
    ```
    """
    for n in 3...6 {
        try original.write(to:file,atomically:true,encoding:.utf8)
        try (n == 6 ? outside:proposal).write(to:root.appendingPathComponent("answer-\(n)"),atomically:true,encoding:.utf8)
        let prompt = "fixture-question-\(n)\nExample.swift 2行目\nlet value = 1\nここだけ修正"
        let branch = try db.history(root.path,session:session).current!
        let ledger = RunLedger(url:db.url,id:UUID().uuidString)
        let started = try db.history(root.path,.begin(branch,ledger.id,prompt,agent,snap.session,true),session:session)
        let reply = try await rex.ask(agent,root:root,session:snap.session,prompt:prompt,editing:true,ledger:ledger,
            selection:agent == .pi ? .selected(model):.standard,editSources:[source],review:{ change in
                guard n != 6,change.presenter == agent,change.files.count == 1,change.files.first?.id == "Example.swift",
                      change.files.first?.original == Data(original.utf8),try Data(contentsOf:file) == Data(original.utf8)
                else {throw Failure("unexpected proposed file or preapproval change")}
                if n == 4 {try concurrent.write(to:file,atomically:true,encoding:.utf8)}
                return n != 3
            }){_,_ in}
        let done = try db.history(root.path,.finish(started.current!,ledger.id,reply,.completed),session:session)
        let expected = n == 3 || n == 6 ? original:n == 4 ? concurrent:"// sample\nlet value = 2\n"
        let actual = try await rex.text(file,root:root)
        guard let decisions = done.runs[started.current!.head]?.decisions,actual == expected else {throw Failure("file or ledger mismatch")}
        if n == 6 {
            guard decisions.isEmpty,reply.contains("適用しませんでした") else {throw Failure("outside scope")}
            continue
        }
        let decision:EditDecision = n == 3 ? .decline:n == 4 ? .recheckFailed:.accept
        guard decisions.count == 1,decisions[0].contains(" UTC · "+decision.label+"\n"),
              reply.contains(n == 3 ? "拒否":n == 4 ? "一致を確認できず":"承認した変更を適用")
        else {throw Failure("edit verification failed at fixture \(n)")}
    }
    print("PASS local Rex / installed \(agent) / selected Swift line / rejection / conflict / approval / outside scope refused")
    let prompt = "fixture-question-7"
    let marker = "回答の途中"
    try marker.write(to:root.appendingPathComponent("answer-7"),atomically:true,encoding:.utf8)
    let current = try db.history(root.path,session:session).current!
    let ledger = RunLedger(url:db.url,id:UUID().uuidString)
    let started = try db.history(root.path,.begin(current,ledger.id,prompt,agent,snap.session,false),session:session)
    let partial = OSAllocatedUnfairLock(initialState:"")
    let job = Task {
        try await rex.ask(agent,root:root,session:snap.session,prompt:prompt,ledger:ledger,
            selection:agent == .pi ? .selected(model):.standard){text,_ in
            partial.withLock{$0 = text}
        }
    }
    for _ in 0..<100 {
        if partial.withLock({$0}) == marker {break}
        try await Task.sleep(for:.milliseconds(100))
    }
    job.cancel()
    do {_ = try await job.value;throw Failure("unexpected completion")} catch is CancellationError {}
    guard partial.withLock({$0}) == marker else {throw Failure("stream marker not received")}
    try ledger.checkpoint(partial.withLock{$0})
    _ = try db.history(root.path,.finish(started.current!,ledger.id,"中断",.cancelled),session:session)
    print("PASS local Rex / installed \(agent) / cancel during stream")
}

private func checkBlockedRelay(_ root:URL) async throws {
    let spool = root.appendingPathComponent("stalled-"+UUID().uuidString)
    let task = Process()
    task.executableURL = URL(fileURLWithPath:"/bin/bash")
    let stalled = #"""
    while ! test -f "$1/q0"; do sleep 0.05; done
    sleep 0.4
    printf 'still running\n'
    exec /bin/sleep 12
    """#
    task.arguments = ["-c",remoteAgentRelay,"takt",spool.path,root.path,
                      "/bin/bash","-c",stalled,"fixture",spool.path]
    task.standardInput = FileHandle.nullDevice
    try task.run()
    defer {if task.isRunning {task.terminate()}}
    let frame = spool.appendingPathComponent("frame")
    func waitFor(_ condition:()->Bool) async throws {
        for _ in 0..<80 {
            if condition() {return}
            try await Task.sleep(for:.milliseconds(50))
        }
        throw Failure("中継の停止または応答待ちがタイムアウトしました。")
    }
    try await waitFor {FileManager.default.fileExists(atPath:frame.path)}
    try Data(repeating:65,count:1_048_576).write(to:spool.appendingPathComponent("q0"),options:.atomic)
    try await waitFor {(try? String(contentsOf:frame,encoding:.utf8)) == "0 data\nstill running\n"}
    precondition(FileManager.default.fileExists(atPath:spool.appendingPathComponent("q0").path))
    try Data().write(to:spool.appendingPathComponent("stop"),options:.atomic)
    try await waitFor {!task.isRunning}
    precondition(task.terminationStatus == 0 && !FileManager.default.fileExists(atPath:spool.path))
    print("PASS relay stalled stdin / output while blocked / stop / spool cleanup")
}

private func checkRelayContact(_ root:URL,remote:Rex,folder:RemoteFolder,snapshot:Snapshot) async throws {
    let spool = URL(fileURLWithPath:"/tmp/takt-rpc-"+UUID().uuidString)
    let marker = root.appendingPathComponent("empty-pulse")
    try Data().write(to:marker)
    let task = Process()
    task.executableURL = URL(fileURLWithPath:"/bin/bash")
    let script = remoteAgentRelay.replacingOccurrences(of:"lease=90",with:"lease=3")
    task.arguments = ["-c",script,"takt",spool.path,root.path,"/bin/sleep","20"]
    task.standardInput = FileHandle.nullDevice
    try task.run()
    defer {if task.isRunning {task.terminate()}}
    let start = ContinuousClock.now
    let renew = Task {
        await remote.renewRelay(folder:folder,initial:snapshot,prefix:["-S","dev"],spool:spool.path,
                                marker:marker,interval:.milliseconds(250))
    }
    defer {renew.cancel()}
    try await Task.sleep(for:.seconds(4))
    guard task.isRunning,FileManager.default.fileExists(atPath:spool.appendingPathComponent("frame").path) else {
        throw Failure("承認待ちの中継が終了しました。")
    }
    renew.cancel()
    await renew.value
    // Simulate a disconnected client. No stop file is ever delivered.
    while task.isRunning && ContinuousClock.now < start.advanced(by:.seconds(9)) {
        try await Task.sleep(for:.milliseconds(80))
    }
    guard !task.isRunning,task.terminationStatus == 0,!FileManager.default.fileExists(atPath:spool.path) else {
        throw Failure("通信断後の中継が終了しませんでした。")
    }
    print("PASS relay contact / idle CLI retained / cancelled renewals / no stop file / automatic cleanup")
}

private func checkRelayReplacement(_ root:URL,remote:Rex,folder:RemoteFolder,snapshot:Snapshot) async throws {
    guard let base = await remote.transport else {fatalError("fixture transport")}
    struct Trace {
        var swapped = false
        var stopped = false
        var frames = 0
    }
    for agent in Harness.allCases {
        for afterReply in [false,true] {
            let trace = OSAllocatedUnfairLock(initialState:Trace())
            let test = Rex {args in
                let command = Array(args.dropFirst(2))
                if trace.withLock({$0.swapped}),command.first == "block" {
                    if command[1] == "ls" {
                        return Data(#"{"blocks":[{"block_id":"new","host_id":"server-a","creator_name":"com.superlogical.terminal"}]}"#.utf8)
                    }
                    guard command[3] == "new",command.last == "pwd" else {throw Failure("fixture route")}
                    return try JSONSerialization.data(withJSONObject:["pwd":root.path])
                }
                let response = try base(args)
                if command.first == "cp" {
                    let name = (command[2] as NSString).lastPathComponent
                    trace.withLock { state in
                        if name == "stop" {state.stopped = true}
                        if name.hasPrefix("q") {
                            state.frames += 1
                            if !afterReply {state.swapped = true}
                        }
                    }
                }
                return response
            }
            do {
                _ = try await test.ask(agent,root:root,session:snapshot.session,prompt:"fixture-prompt",remote:folder) {text,_ in
                    if afterReply && !text.isEmpty {trace.withLock{$0.swapped = true}}
                }
                fatalError("terminal replacement accepted")
            } catch let failure as Failure {
                precondition(failure.localizedDescription.contains("実行開始時のリモート端末"))
            }
            let result = trace.withLock{$0}
            precondition(result.swapped && result.stopped && (afterReply ? result.frames > 1 : result.frames == 1))
        }
    }
    print("PASS relay terminal replacement / same host and path / Codex and Pi / no next input or completion / stop delivered")
}

private func verifyPinnedQueries(_ folder:RemoteFolder) async throws {
    let calls = OSAllocatedUnfairLock(initialState:[[String]]())
    let duplicate = OSAllocatedUnfairLock(initialState:false)
    let rex = Rex { args in
        calls.withLock{$0.append(args)}
        if args == ["hosts","--json"] {return Data(#"{"hosts":[{"host":{"id":"registration","label":"dev"}}]}"#.utf8)}
        if args == ["api","call","server.status"] {return Data(#"{"host_id":"local"}"#.utf8)}
        guard args.starts(with:["-S","dev"]) else {fatalError("unbound route")}
        switch args[2] {
        case "api":return Data(#"{"host_id":"server-a"}"#.utf8)
        case "ls":
            return try JSONSerialization.data(withJSONObject:["sessions":["one","two","three"].map{["session_id":$0,"label":"same"]}])
        case "block" where args[3] == "ls":
            let name = args[5]
            let target = name == "two" || (name == "three" && duplicate.withLock{$0})
            let blocks = (0..<10).map { i in
                ["host_id":"server-a","creator_name":"com.superlogical.terminal","block_id":i == 0 && target ? "second":name+String(i)]
            }
            return try JSONSerialization.data(withJSONObject:["blocks":blocks])
        case "block" where args.last == "pwd":
            return try JSONSerialization.data(withJSONObject:["pwd":args[5] == "second" ? folder.path:"/other"])
        default:fatalError("unexpected request")
        }
    }
    let pinned = try await rex.connectRemote(folder)
    let fast = calls.withLock{let list = $0;$0 = [];return list}
    precondition(pinned.block == "second" && pinned.session == "two" && fast.count == 7 && !fast.contains{$0.last == "pwd"})
    var legacy = folder
    legacy.terminal = nil
    let matched = try await rex.connectRemote(legacy)
    let full = calls.withLock{let list = $0;$0 = [];return list}
    precondition(matched.sameTerminal(as:pinned) && full.count == 37 && full.filter{$0.last == "pwd"}.count == 30)
    duplicate.withLock{$0 = true}
    do {_ = try await rex.connectRemote(folder);fatalError("duplicate in another session")}
    catch let error as Failure {precondition(error.localizedDescription.contains("一意"))}
    print("PASS remote 30 terminals / pinned 7 calls / legacy 37 calls / cross-session duplicates refused")
}

extension Rex {
    // Opt-in only. Never execute in a project's directory or type into a live shell.
    func checkLiveRemoteFiles(_ server:RemoteServer)throws {
        guard server.sessions.count == 1,let terminal = server.terminals.first else {throw Failure("一意のセッションが必要です。")}
        let root = "/tmp/takt-probe-"+UUID().uuidString
        let folder = RemoteFolder(registration:server.host.id,server:server.server,label:server.host.label,path:root,
                                  terminal:.init(session:terminal.session,block:terminal.block))
        let snapshot = try connectRemote(folder)
        func run(_ script:String)throws {
            let prefix = try remotePrefix(folder)
            _ = try call(prefix+["run","-s",snapshot.session,"--shell=none","--focus=false","--wait","--json","--","/bin/sh","-c",script,"takt",root])
        }
        try run(#"""
        set -eu
        umask 077
        mkdir "$1"
        cd -P "$1"
        export PATH="$HOME/.local/bin:$HOME/.nix-profile/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"
        printf '%s\n' 'let title = "確認"' > Example.swift
        for tool in codex pi git; do
          if command -v "$tool" >/dev/null; then touch "$tool.available"; fi
        done
        """#)
        func cleanup()throws {
            try run(#"set -eu; cd -P "$1"; test "$PWD" = "$1"; rm -f Example.swift codex.available pi.available git.available; cd /; rmdir "$1""#)
        }
        var cleaned = false
        defer {if !cleaned {do {try cleanup(); print("PASS deferred cleanup")} catch {print("FAIL deferred cleanup")}}}
        let url = URL(fileURLWithPath:root,isDirectory:true)
        let names = try remoteList(url,folder:folder,block:snapshot.block).map(\.name)
        guard names.contains("Example.swift") else {throw Failure("一覧")}
        print("PASS remote tree · executables",["codex","pi","git"].filter{names.contains($0+".available")})
        let content = try remoteRead(url.appendingPathComponent("Example.swift"),folder:folder,session:snapshot.session,diff:false)
        guard content == "let title = \"確認\"\n" else {throw Failure("UTF-8")}
        print("PASS remote read")
        try cleanup()
        cleaned = true
        print("PASS pinned remote terminal / UTF-8 via run and cp / cleanup")
    }
}
