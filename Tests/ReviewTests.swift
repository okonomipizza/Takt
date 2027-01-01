import Foundation

func checkReview(_ dir:URL) throws {
    let root = dir.appendingPathComponent("project",isDirectory:true)
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
    let file = root.appendingPathComponent("sample.swift")
    try "old".write(to:file,atomically:true,encoding:.utf8)
    let link = root.appendingPathComponent("linked.swift")
    try FileManager.default.createSymbolicLink(at:link,withDestinationURL:file)
    func proposal(_ path:String,op:String = "update")->EditReview? {
        EditReview(root:root,thread:"A",turn:"T",item:"I",changes:[["path":path,"kind":["type":op],"diff":"-old\n+new"]])
    }
    precondition(proposal("sample.swift") != nil && proposal("missing.swift") == nil)
    precondition(proposal("linked.swift") == nil && proposal("../escape",op:"add") == nil)
    precondition(proposal(".env",op:"add") == nil && proposal("sample.swift",op:"add") == nil)
    let added = proposal("new.swift",op:"add")!
    try "collision".write(to:root.appendingPathComponent("new.swift"),atomically:true,encoding:.utf8)
    precondition(!added.unchanged())

    func prepare() throws -> AgentProtocol {
        var agent = AgentProtocol(.codex,cwd:root.path,prompt:"test",editing:true)
        _ = try agent.receive(Data(#"{"id":1,"result":{"userAgent":"test"}}"#.utf8))
        let response:[String:Any] = ["id":2,"result":["cwd":root.path,"thread":["id":"A"],"sandbox":["type":"readOnly"],"approvalPolicy":"on-request","approvalsReviewer":"user"] as [String:Any]]
        _ = try agent.receive(JSONSerialization.data(withJSONObject:response))
        _ = try agent.receive(Data(#"{"id":3,"result":{"turn":{"id":"T"}}}"#.utf8))
        _ = try agent.receive(Data(#"{"method":"item/started","params":{"threadId":"A","turnId":"T","item":{"type":"fileChange","id":"I","changes":[{"path":"sample.swift","kind":{"type":"update"},"diff":"-old\n+new"}]}}}"#.utf8))
        return agent
    }
    let request = #"{"id":83,"method":"item/fileChange/requestApproval","params":{"threadId":"A","turnId":"T","itemId":"I"}}"#
    var agent = try prepare()
    _ = try agent.receive(Data(request.utf8))
    let accept = try agent.resolve(agent.pending!.id,allow:true)
    precondition(accept.contains("accept") && !accept.contains("acceptForSession"))
    let replay = try agent.receive(Data(request.utf8))
    precondition(replay.first?.contains("decline") == true)
    for invalid in [request.replacingOccurrences(of:"\"T\"",with:"\"X\""),
                    request.replacingOccurrences(of:"\"itemId\"",with:"\"grantRoot\":\"/\",\"itemId\"")] {
        var test = try prepare()
        let refused = try test.receive(Data(invalid.utf8))
        precondition(refused.first?.contains("decline") == true && test.pending == nil)
    }
    var denied = try prepare()
    _ = try denied.receive(Data(request.utf8))
    let refusal = try denied.resolve(denied.pending!.id,allow:false)
    precondition(refusal.contains("decline"))
    var stale = try prepare()
    _ = try stale.receive(Data(request.utf8))
    try "changed".write(to:file,atomically:true,encoding:.utf8)
    let decision = try stale.resolve(stale.pending!.id,allow:true)
    precondition(decision.contains("decline"))
    print("PASS manual edit approval / stale content / replay / grantRoot / links / collisions")
}

func checkRunHistory(_ dir:URL) throws {
    let database = dir.appendingPathComponent("runs.sqlite")
    let store = Notebook(url:database)
    let scope = dir.path
    for mode in ["reject","stale","accept"] {
        let root = dir.appendingPathComponent("pi-"+mode)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        let file = root.appendingPathComponent("sample.swift")
        let original = "// test\nlet n = 1\n"
        try Data(original.utf8).write(to:file)
        let ledger = RunLedger(url:database,id:UUID().uuidString)
        let initial = try store.history(root.path)
        _ = try store.history(root.path,.begin(initial.current!,ledger.id,"edit",.pi,"rex-a",true))
        let source = QuoteSource(path:"sample.swift",diff:false,content:original)
        let answer = """
        ```takt-edit
        {"path":"sample.swift","line":2,"before":["let n = 1"],"after":["let n = 2"]}
        ```
        """
        for invalid in ["other.swift","../sample.swift"] {
            precondition((try? QuotedEdit(answer:answer.replacingOccurrences(of:"sample.swift",with:invalid),root:root,sources:[source],run:ledger.id)) == nil)
        }
        let proposal = try QuotedEdit(answer:answer,root:root,sources:[source],run:ledger.id)
        precondition(proposal.review.presenter == .pi && proposal.review.files[0].diff.contains("-let n = 1\n+let n = 2"))
        try ledger.request(proposal.review)
        if mode == "stale" {try Data("changed".utf8).write(to:file)}
        let applied = try proposal.apply(ledger:ledger,accepted:mode != "reject")
        precondition(applied == (mode == "accept"))
        precondition((try? proposal.apply(ledger:ledger,accepted:true)) == nil)
        let result = try String(contentsOf:file,encoding:.utf8)
        precondition(result == (mode == "accept" ? "// test\nlet n = 2\n":mode == "stale" ? "changed":original))
    }
    let scopeCode = QuoteSource(path:"Player.swift",diff:false,content:"",selectedLines:[2,3,4,7,8])
    let scopeDiff = QuoteSource(path:"Player.swift",diff:true,content:"",selectedLines:[2,3,4,8,10])
    let scopeOther = QuoteSource(path:"Other.swift",diff:false,content:"")
    let scopeEmpty = QuoteSource(path:"Player.swift",diff:true,content:"",selectedLines:[])
    precondition(EditScope([scopeCode,scopeOther,scopeDiff]).targets.map(\.label) == ["Player.swift · 2–4、8 行目"])
    precondition(EditScope([scopeCode,scopeEmpty]).targets.isEmpty)
    precondition(EditScope([scopeOther]).targets.map(\.label) == ["Other.swift · 全文"])
    let disjoint = QuoteSource(path:"Player.swift",diff:true,content:"",selectedLines:[1])
    precondition(EditScope([scopeCode,disjoint]).targets.isEmpty)
    for diff in [false,true] {
        let source = QuoteSource(path:"Player.swift",diff:diff,content:"",selectedLines:[2,3,4])
        let phrase = (diff ? "変更後の":"")+"２行目から４行目までだけ修正して。"
        precondition(OperationRequest.parse(phrase,spoken:true).intent == .editLines)
        precondition(RequestPreset.resolve(draft:phrase,sources:[source],canEdit:true) == .selectedEdit)
        for invalid in [[],[scopeCode],[source,source],[QuoteSource(path:"Player.swift",diff:!diff,content:"",selectedLines:[2,3,4])]] {
            precondition(RequestPreset.resolve(draft:phrase,sources:invalid,canEdit:true) == .unresolvedEdit)
        }
        for invalid in ["変更前の2行目から4行目だけ修正","表示の2行目から4行目だけ修正","追記\n"+phrase,"1行目から999999999行目だけ直して"] {
            precondition(RequestPreset.resolve(draft:invalid,sources:[source],canEdit:true) == .unresolvedEdit)
        }
        precondition(RequestPreset.resolve(draft:phrase,sources:[source],canEdit:false) == .unresolvedEdit)
    }
    for invalid in ["１行目だけ修正しないで","３行目から１行目だけ修正","0行目だけ修正","1行目だけ修正して？"] {
        precondition(NumberedSelection.edit(invalid) == nil)
    }
    let exact = QuoteSource(path:"Player.swift",diff:true,content:"",selectedLines:[6,7,8])
    for phrase in ["変更後の、６行目から、８行目だけ、修正して。","変更後の6行目から,8行目だけ直して"] {
        precondition(OperationRequest.parse(phrase,spoken:true).intent == .editLines)
        precondition(RequestPreset.resolve(draft:phrase,sources:[exact],canEdit:true) == .selectedEdit)
    }
    for phrase in ["1 2行目だけ修正","１　２行目だけ直して","1、2行目だけ修正","8行目から6行目だけ修正",
                   "6行目だけ修正。いや、8行目だけ修正して","ここだけ修正。続けてテストして","ここだけ、修正して。いや、他も直して","ここだけ修正\n1行目を図にして"] {
        precondition(OperationRequest.parse(phrase,spoken:true).intent != .editLines)
        precondition(RequestPreset.resolve(draft:phrase,sources:[scopeOther],canEdit:true) == .unresolvedEdit)
    }
    precondition(RequestPreset.resolve(draft:"ここだけ、修正して。",sources:[exact],canEdit:true) == .selectedEdit)
    print("PASS scoped dictation / pauses / separated digits / correction / mixed diagram stays read-only")
    print("PASS numbered editing / exact worktree and code ranges / wrong side / ambiguity / read-only")
    for phrase in ["ここだけ修正"," ここだけ 直してください。","この部分だけ修正して！"] {
        precondition(RequestPreset.resolve(draft:phrase,sources:[scopeCode],canEdit:true) == .selectedEdit)
        precondition(RequestPreset.resolve(draft:"既存の下書き\n"+phrase,sources:[scopeOther],canEdit:true) == .unresolvedEdit)
        precondition(RequestPreset.resolve(draft:phrase,sources:[scopeDiff],canEdit:false) == .unresolvedEdit)
        for sources in [[],[scopeOther],[scopeEmpty],[scopeDiff,scopeCode]] {
            precondition(RequestPreset.resolve(draft:phrase,sources:sources,canEdit:true) == .unresolvedEdit)
        }
    }
    for phrase in ["ここだけ修正しないで","「ここだけ修正」の説明","ここだけ直して？","図にしてほしくない","ここを説明して"] {
        precondition(RequestPreset.resolve(draft:phrase,sources:[scopeDiff],canEdit:true) == .standard)
    }
    precondition(RequestPreset.resolve(draft:"図にして。",sources:[],canEdit:false) == .visual)
    let priorAnswer = Message(id:"one",body:"回答",origin:"root",role:"Codex")
    precondition(History(messages:[priorAnswer]).previousAnswer?.text.hasSuffix("回答") == true)
    for role in ["user","status","memo","merge"] {
        let latest = Message(id:"two",body:"別件",origin:"child",role:role)
        precondition(History(messages:[priorAnswer,latest]).previousAnswer == nil)
    }
    precondition(RequestPreset.resolve(draft:"直前の回答を図にして。",sources:[],canEdit:false) == .previousVisual)
    print("PASS previous answer / no skipping status, question, merge or note / explicit visual request")
    print("PASS draft presets / explicit selection / visual / negation / read-only branch / ambiguity")
    print("PASS edit scope / shared label and validation / no overlap / deletion / unrelated full file")
    print("PASS Pi edit / quoted file / rejection / stale / approval / replay")
    for stale in [true,false] {
        let root = dir.appendingPathComponent("selection-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        let file = root.appendingPathComponent("file.swift")
        try Data("A\nB\nC\n".utf8).write(to:file)
        let ledger = RunLedger(url:database,id:UUID().uuidString)
        let initial = try store.history(root.path)
        _ = try store.history(root.path,.begin(initial.current!,ledger.id,"ここだけ修正",.pi,"rex-a",true))
        let patch = "@@ -1,3 +1,3 @@\n A\n-X\n+B\n C\n"
        let selection = PatchSelection.unifiedRows(path:"file.swift",text:patch,range:patch.range(of:"+B")!,rows:PatchRow.parse(patch))!
        precondition(selection.lines == [2] && selection.text.contains("変更後 作業ツリー 2 行目"))
        let source = QuoteSource(path:"file.swift",diff:true,content:patch,selectedLines:selection.lines)
        let reply = "```takt-edit\n"+#"{"path":"file.swift","line":2,"before":["B"],"after":["新"]}"#+"\n```"
        let outside = reply.replacingOccurrences(of:"2",with:"3").replacingOccurrences(of:"B",with:"C")
        precondition((try? QuotedEdit(answer:outside,root:root,sources:[source],run:ledger.id)) == nil)
        let code = "A\nB\nC\n"
        let lines = CodeQuote.selectedLines(text:code,range:code.range(of:"B\n")!)
        let selected = QuoteSource(path:"file.swift",diff:false,content:code,selectedLines:lines)
        let full = QuoteSource(path:"file.swift",diff:false,content:code)
        let extra = QuoteSource(path:"file.swift",diff:false,content:code,selectedLines:[3])
        let outdated = QuoteSource(path:"file.swift",diff:false,content:"old",selectedLines:[2])
        func accepts(_ body:String,_ quotes:[QuoteSource]) -> Bool {
            (try? QuotedEdit(answer:body,root:root,sources:quotes,run:ledger.id)) != nil
        }
        precondition(lines == [2] && accepts(reply,[selected]) && accepts(outside,[full]))
        precondition(!accepts(outside,[full,selected]) && accepts(outside,[selected,extra]))
        precondition(!accepts(outside,[selected,extra,source]) && !accepts(reply,[source,extra]))
        precondition(accepts(reply,[source,selected]) && !accepts(reply,[source,outdated]))
        let long = String(repeating:"あ\r\n",count:2001)
        precondition(CodeQuote.selectedLines(text:long,range:long.startIndex..<long.endIndex) == Set(1...2000))
        let proposal = try QuotedEdit(answer:reply,root:root,sources:[source],run:ledger.id)
        precondition(proposal.verifyDiff{_ in patch} && !proposal.verifyDiff{_ in "different"})
        try ledger.request(proposal.review)
        let applied = try proposal.apply(ledger:ledger,accepted:true,readDiff:{_ in stale ? "changed HEAD":patch})
        let saved = try String(contentsOf:file,encoding:.utf8)
        precondition(applied != stale && saved == (stale ? "A\nB\nC\n":"A\n新\nC\n"))
    }
    print("PASS Pi code selection / full file / combined Diff / stale code / CRLF truncation")
    print("PASS Pi Diff selection / paired quote / rejected outside selection / stale HEAD / approved edit")
    for separator in ["\n","\r\n"] {
        let root = dir.appendingPathComponent("batch-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        let file = root.appendingPathComponent("a.swift")
        let original = ["A","B","C","D",""].joined(separator:separator)
        try Data(original.utf8).write(to:file)
        let ledger = RunLedger(url:database,id:UUID().uuidString)
        let initial = try store.history(root.path)
        _ = try store.history(root.path,.begin(initial.current!,ledger.id,"batch",.pi,"rex-a",true))
        let source = QuoteSource(path:"a.swift",diff:false,content:original)
        let first = #"{"path":"a.swift","line":1,"before":["A"],"after":["X","Y"]}"#
        let last = #"{"path":"a.swift","line":3,"before":["C","D"],"after":["Z"]}"#
        func proposal(_ entries:[String]) throws -> QuotedEdit {
            let reply = "```takt-edit\n["+entries.joined(separator:",")+"]\n```\n"
            return try QuotedEdit(answer:reply,root:root,sources:[source],run:ledger.id)
        }
        for bad in [first,last.replacingOccurrences(of:"C",with:"wrong"),last.replacingOccurrences(of:"a.swift",with:"b.swift")] {
            precondition((try? proposal([first,bad])) == nil)
        }
        let edit = try proposal([last,first])
        precondition(edit.review.files[0].diff.contains("@@ -3,2 +4,1 @@"))
        let unchanged = try Data(contentsOf:file)
        precondition(unchanged == Data(original.utf8))
        try ledger.request(edit.review)
        let applied = try edit.apply(ledger:ledger,accepted:true)
        let output = try Data(contentsOf:file)
        precondition(applied && output == Data(["X","Y","B","Z",""].joined(separator:separator).utf8))
    }
    print("PASS Pi batch / shifted lines / overlap / mismatched hunks / LF and CRLF")
    try checkPiRecovery(store,scope+"pi-recovery")
    try checkInstructions(store,scope+"steer")
    // Simulate a pre-command-history database in this disposable fixture.
    let prior = try store.history(scope+"steer"+Harness.codex.rawValue)
    try Connection(database).run("DROP TABLE command_history")
    let upgraded = try store.history(scope+"steer"+Harness.codex.rawValue)
    precondition(prior.messages.map(\.id) == upgraded.messages.map(\.id) && !prior.messages.isEmpty)
    precondition(upgraded.runs.values.allSatisfy{$0.commands.isEmpty})
    let first = try store.history(scope)
    let ledger = RunLedger(url:database,id:UUID().uuidString)
    let started = try store.history(scope,.begin(first.current!,ledger.id,"question",.codex,"rex-a",true))
    let message = started.messages.last!.id
    precondition(started.runs[message]?.outcome == "pending")
    try ledger.checkpoint("途中の回答")
    let review = EditReview(root:dir,thread:"thread",turn:"turn",item:"item",
                            changes:[["path":"new.txt","kind":["type":"add"],"diff":"unrecorded content"]])!
    try ledger.request(review)
    let reopened = try Notebook(url:database).history(scope)
    let pending = reopened.runs[message]!
    precondition(pending.label == "結果未確認" && pending.draft == "途中の回答")
    precondition(pending.decisions.first!.contains("判断未確認") && !pending.decisions.first!.contains("unrecorded content"))
    try ledger.decide(review,decision:.accept)
    do {
        try ledger.decide(review,decision:.decline)
        fatalError("decision overwritten")
    } catch is Failure {}
    let link = HarnessLink(host:"host",cwd:"/tmp",thread:"A",turn:"T")
    try ledger.bind(link)
    func lookup(_ branch:ThreadNode,_ host:String = "host") throws -> HarnessLink? {
        try HarnessLink.latest(database,branch:branch,host:host,cwd:"/tmp",session:"rex-a")
    }
    let unfinished = try lookup(started.current!)
    precondition(unfinished == nil)
    var log = ExecutionLog()
    log.codex("item/completed",["item":["type":"commandExecution","id":"one","command":"fixture-command","aggregatedOutput":"fixture-output","status":"completed","exitCode":7,"durationMs":29]])
    log.codex("item/started",["item":["type":"commandExecution","id":"two","status":"inProgress"]])
    let finished = try store.history(scope,.finish(started.current!,ledger.id,"answer",.completed,commands:log.receipts))
    let rawRows = try Connection(database).run("SELECT * FROM command_history WHERE run_id=? ORDER BY position",[ledger.id])
    precondition(rawRows == [[ledger.id,"0","失敗","7","29"],[ledger.id,"1","状態不明","",""]])
    let reopenedCommands = try store.history(scope).runs[message]?.commands
    precondition(reopenedCommands == [.init(status:.failed,exit:7,duration:29),.init(status:.unknown,exit:nil,duration:nil)])
    let beforeReply = try store.history(scope,.fork(finished.current!,message,"before reply"))
    precondition(beforeReply.runs[message]?.commands.isEmpty == true)
    _ = try store.history(scope,.select(finished.current!.id))
    print("PASS command history / reopen / missing exit / fork isolation")
    precondition(finished.runs[message]?.draft == "" && finished.runs[message]?.decisions.first?.contains("今回のみ許可") == true)
    let recovered = try lookup(finished.current!)
    let wrong = try lookup(finished.current!,"other")
    precondition(recovered == link && wrong == nil)
    precondition(finished.messages.map(\.body) == ["question","answer"])
    do {
        try ledger.checkpoint("late")
        fatalError("late checkpoint")
    } catch is Failure {}
    do {
        _ = try store.history(scope,.begin(finished.current!,ledger.id,"duplicate",.codex,"rex-a",false))
        fatalError("duplicate run")
    } catch is Failure {}
    let intact = try store.history(scope)
    precondition(intact.messages.count == 2 && intact.current == finished.current)
    let interrupted = RunLedger(url:database,id:UUID().uuidString)
    let attempt = try store.history(scope,.begin(intact.current!,interrupted.id,"second",.pi,"rex-a",false))
    try interrupted.checkpoint("部分")
    let stopped = try store.history(scope,.finish(attempt.current!,interrupted.id,"stopped",.cancelled))
    precondition(stopped.runs[attempt.current!.head]?.draft == "部分")
    let child = try store.history(scope,.fork(stopped.current!,message,"child"))
    precondition(child.runs.count == 1 && child.messages.count == 1)
    let other = try store.history(scope+"other")
    precondition(other.runs.isEmpty)
    let piLedger = RunLedger(url:database,id:UUID().uuidString)
    let chosen = PiModel(["provider":"ollama-cloud","id":"deepseek-fixture"])!
    let choice = PiChoice(host:"host",cwd:"/tmp",model:chosen)
    let piRun = try store.history(scope+"other",.begin(other.current!,piLedger.id,"pi",.pi,"rex-b",false,choice:choice))
    let beforeAnswer = try PiChoice.latest(database,branch:piRun.current!,host:"host",cwd:"/tmp",session:"rex-b")
    precondition(beforeAnswer == nil)
    let piLink = HarnessLink(host:"host",cwd:"/tmp",thread:UUID().uuidString,turn:"1234")
    try piLedger.bind(piLink,agent:.pi)
    let piDone = try store.history(scope+"other",.finish(piRun.current!,piLedger.id,"reply",.completed))
    let loaded = try HarnessLink.latest(database,branch:piDone.current!,host:"host",cwd:"/tmp",session:"rex-b",agent:.pi)
    let crossed = try HarnessLink.latest(database,branch:piDone.current!,host:"host",cwd:"/tmp",session:"rex-b",agent:.codex)
    precondition(loaded == piLink && crossed == nil)
    let reopenedPi = try Notebook(url:database).history(scope+"other")
    precondition(reopenedPi.runs[piRun.current!.head]?.requestedModel == chosen)
    func remembered(_ branch:ThreadNode,host:String = "host",cwd:String = "/tmp",session:String = "rex-b")throws -> PiModel? {
        try PiChoice.latest(database,branch:branch,host:host,cwd:cwd,session:session)
    }
    let main = piDone.current!
    let values = try [remembered(main),remembered(main,host:"other"),remembered(main,cwd:"/other"),remembered(main,session:"other")]
    precondition(values == [chosen,nil,nil,nil])
    let forkPi = try store.history(scope+"other",.fork(main,main.head,"other"))
    let inherited = try remembered(forkPi.current!)
    precondition(inherited == nil)
    _ = try store.history(scope+"other",.select(main.id))
    let useDefault = try store.history(scope+"other",.begin(main,"pi-default","default",.pi,"rex-b",false))
    _ = try store.history(scope+"other",.finish(useDefault.current!,"pi-default","ok",.completed))
    let reset = try remembered(main)
    precondition(reset == nil)
    print("PASS Pi choice / completed run / restart / terminal and branch isolation / default reset")
    let key = scope+"recovery"
    let initial = try store.history(key)
    let task = RunLedger(url:database,id:UUID().uuidString)
    let live = try store.history(key,.begin(initial.current!,task.id,"read",.codex,"rex-a",false))
    var rpc = AgentProtocol(.codex,cwd:"/tmp",prompt:"read")
    rpc.saveHost = "host"
    for line in [#"{"id":1,"result":{"userAgent":"fixture"}}"#,
                 #"{"id":2,"result":{"thread":{"id":"A","ephemeral":false,"cwd":"/tmp"},"cwd":"/tmp","approvalPolicy":"never","sandbox":{"type":"readOnly","networkAccess":false}}}"#,
                 #"{"id":3,"result":{"turn":{"id":"T"}}}"#] {
        _ = try rpc.receive(Data(line.utf8))
        try rpc.checkpointTurn(task)
    }
    let began = #"{"method":"item/started","params":{"threadId":"A","turnId":"T","item":{"type":"commandExecution","id":"cmd","status":"inProgress","command":"fixture"}}}"#
    _ = try rpc.receive(Data(began.utf8))
    try rpc.checkpointTurn(task)
    let pendingCommands = try Notebook(url:database).history(key).runs[live.current!.head]!.commands
    precondition(pendingCommands == [.init(status:.unknown,exit:nil,duration:nil)])
    let ended = #"{"method":"item/completed","params":{"threadId":"A","turnId":"T","item":{"type":"commandExecution","id":"cmd","status":"completed","exitCode":0,"durationMs":32}}}"#
    _ = try rpc.receive(Data(ended.utf8))
    try rpc.checkpointTurn(task)
    for turn in ["T","other"] {
        let json = #"{"method":"thread/tokenUsage/updated","params":{"threadId":"A","turnId":"\#(turn)","tokenUsage":{"last":{"totalTokens":\#(turn == "T" ? 42 : 99)},"total":{"totalTokens":777}}}}"#
        _ = try rpc.receive(Data(json.utf8))
        try rpc.checkpointTurn(task)
    }
    let afterCrash = try Notebook(url:database).history(key)
    precondition(afterCrash.runs[live.current!.head]?.usage == .init(source:.codex,total:42))
    let receipts = afterCrash.runs[live.current!.head]!.commands
    precondition(receipts == [.init(status:.success,exit:0,duration:32)])
    let savedLink = afterCrash.runs[live.current!.head]!.recovery!
    precondition(savedLink.turn == "T" && savedLink.thread == "A" && !rpc.done)
    do {
        _ = try store.history(key,.recover(live.current!,task.id,"other",savedLink,"wrong"))
        fatalError("wrong Rex session")
    } catch is Failure {}
    let restored = try store.history(key,.recover(live.current!,task.id,"rex-a",savedLink,"answer"))
    precondition(restored.messages.count == 2 && restored.runs[live.current!.head]?.outcome == "completed")
    do {
        _ = try store.history(key,.recover(restored.current!,task.id,"rex-a",savedLink,"again"))
        fatalError("duplicate recovery")
    } catch is Failure {}
    do {
        try task.checkpointCommands(pendingCommands)
        fatalError("late command checkpoint")
    } catch is Failure {}
    let preserved = try store.history(key).runs[live.current!.head]!.commands
    precondition(preserved == receipts)
    print("PASS command checkpoint / interrupted Codex / recovery / late update refusal")
    print("PASS early turn checkpoint / restart / session check / one-time reply")
    print("PASS run ledger / crash recovery / approval immutability / rollback / branch ancestry")
}

private func checkPiRecovery(_ store:Notebook,_ path:String) throws {
    let state = Data(#"{"type":"response","id":"takt","command":"get_state","success":true,"data":{"sessionId":"01961234-0000-7000-8000-000000000000","sessionFile":"fixture.jsonl","messageCount":0,"isStreaming":false,"pendingMessageCount":0}}"#.utf8)
    let history = #"{"type":"response","id":"recover","command":"get_entries","success":true,"data":{"leafId":"end","entries":[{"type":"message","id":"ask","message":{"role":"user","content":[{"type":"text","text":"fixture"}]}},{"type":"message","id":"end","parentId":"ask","message":{"role":"assistant","stopReason":"stop","content":[{"type":"thinking","thinking":"hidden"},{"type":"text","text":"reply"}]}}]}}"#
    let start = try store.history(path)
    let ledger = RunLedger(url:store.url,id:UUID().uuidString)
    let live = try store.history(path,.begin(start.current!,ledger.id,"fixture",.pi,"rex-a",false))
    var outbound = AgentProtocol(.pi,cwd:path,prompt:"fixture")
    outbound.saveHost = "host"
    let frames = try outbound.receive(state)
    try outbound.checkpointTurn(ledger)
    precondition(frames.count == 1 && frames[0].contains("prompt"))
    let tool = #"{"type":"tool_execution_end","toolName":"bash","toolCallId":"test","isError":true,"durationMs":45}"#
    _ = try outbound.receive(Data(tool.utf8))
    try outbound.checkpointTurn(ledger)
    let lost = try store.history(path,.finish(live.current!,ledger.id,"切断",.unknown,commands:[.init(status:.unknown,exit:nil,duration:nil)]))
    precondition(lost.runs[live.current!.head]?.commands == [.init(status:.failed,exit:nil,duration:45)])
    print("PASS Pi command checkpoint / disconnect / stale UI snapshot ignored")
    let link = try Notebook(url:store.url).history(path).runs[live.current!.head]!.recovery!
    precondition(link.turn.hasPrefix("pending:") && !link.turn.contains("fixture"))
    var reader = AgentProtocol(.pi,cwd:path,prompt:nil)
    reader.recovery = link
    let requests = try reader.receive(state)
    precondition(requests.count == 1 && requests[0].contains("get_entries") && !requests[0].contains("prompt"))
    for (from,to) in [("fixture","different"),("stop\"","error\""),("parentId\":\"ask","parentId\":\"other"),("leafId\":\"end","leafId\":\"next")] {
        var wrong = reader
        do {
            _ = try wrong.receive(Data(history.replacingOccurrences(of:from,with:to).utf8))
            fatalError("incorrect Pi reply")
        } catch is Failure {}
    }
    let result = try reader.receive(Data(history.utf8))
    precondition(result.isEmpty && reader.done && reader.answer == "reply" && reader.turn == "end")
    let recovered = try store.history(path,.recover(lost.current!,ledger.id,"rex-a",link,reader.answer,.pi,reader.turn))
    let last = try HarnessLink.latest(store.url,branch:recovered.current!,host:"host",cwd:path,session:"rex-a",agent:.pi)
    precondition(last?.turn == "end" && recovered.messages.last?.role == "Pi")
    do {
        _ = try store.history(path,.recover(recovered.current!,ledger.id,"rex-a",link,reader.answer,.pi,reader.turn))
        fatalError("duplicate Pi reply")
    } catch is Failure {}
    print("PASS Pi recovery / prompt binding / interrupted run / read-only exchange / continuation / duplicate refusal")
}

private func checkInstructions(_ store:Notebook,_ path:String) throws {
    for agent in Harness.allCases {
        let scope = path+agent.rawValue
        let ledger = RunLedger(url:store.url,id:UUID().uuidString)
        let initial = try store.history(scope)
        let live = try store.history(scope,.begin(initial.current!,ledger.id,"fixture",agent,"rex",false))
        var rpc = AgentProtocol(agent,cwd:"/tmp",prompt:"fixture")
        try ledger.enqueue("cancel",agent:agent)
        let cancelled = ledger.instruction!
        try ledger.transition(cancelled,to:.cancelled)
        ledger.release(ledger.instruction!)
        try ledger.enqueue("変更を確認",agent:agent)
        let before = try rpc.nextInstruction(ledger)
        precondition(before.isEmpty)
        let events = agent == .codex ?
          [#"{"id":1,"result":{"userAgent":"fixture"}}"#,#"{"id":2,"result":{"thread":{"id":"A"}}}"#,#"{"id":3,"result":{"turn":{"id":"T"}}}"#] :
          [#"{"type":"response","id":"takt","command":"get_state","success":true,"data":{}}"#,#"{"type":"agent_start"}"#]
        for event in events {_ = try rpc.receive(Data(event.utf8),ledger:ledger)}
        let frame = try rpc.nextInstruction(ledger)
        let repeated = try rpc.nextInstruction(ledger)
        precondition(frame.count == 1 && repeated.isEmpty && frame[0].contains("変更を確認"))
        let json = try JSONSerialization.jsonObject(with:Data(frame[0].utf8)) as! [String:Any]
        let id = ledger.instruction!.id
        precondition(json["id"] as? String == id)
        let response:[String:Any]
        if agent == .codex {
            let params = json["params"] as! [String:Any]
            precondition(params["expectedTurnId"] as? String == "T" && params["threadId"] as? String == "A")
            response = ["id":id,"result":["turnId":"T"]]
        } else {
            precondition(json["type"] as? String == "steer")
            response = ["id":id,"type":"response","command":"steer","success":true,"data":["disposition":"queued"]]
        }
        let ack = try JSONSerialization.data(withJSONObject:response)
        _ = try rpc.receive(ack,ledger:ledger)
        _ = try rpc.receive(ack,ledger:ledger)
        precondition(ledger.instruction?.state == .accepted)
        ledger.release(ledger.instruction!)
        try ledger.enqueue("too late",agent:agent)
        let finished = try store.history(scope,.finish(live.current!,ledger.id,"done",.completed))
        precondition(finished.messages.map(\.role) == ["user","instruction",agent.rawValue])
        precondition(finished.recentContext.contains("追加指示） · 変更を確認"))
        precondition(!finished.recentContext.contains("cancel") && !finished.recentContext.contains("too late"))
        let early = try store.history(scope,.fork(finished.current!,live.current!.head,"質問時点"))
        precondition(early.forkContext == "user · fixture")
        precondition(early.messages.count == 1 && !early.recentContext.contains("変更を確認"))
        precondition(early.runs[live.current!.head]?.instructions.isEmpty == true)
        let parent = try store.history(scope,.select(finished.current!.id))
        let after = try store.history(scope,.fork(parent.current!,parent.messages[1].id,"指示時点"))
        precondition(after.messages.map(\.body) == ["fixture","変更を確認"])
        precondition(after.forkContext == "user · fixture\n\n追加指示 · 変更を確認")
        _ = try store.history(scope,.select(parent.current!.id))
        let full = try store.history(scope,.fork(parent.current!,finished.messages.last!.id,"回答時点"))
        let own = try store.history(scope,.append(full.current!,"child only","memo"))
        precondition(own.forkContext == "user · fixture\n\n追加指示 · 変更を確認\n\n"+agent.rawValue+" · done")
        precondition(parent.forkContext == nil)
        let receipts = finished.runs[live.current!.head]!.instructions
        precondition(receipts == ["取消済み · cancel","受付済み · 変更を確認","未送信 · too late"])
        do {_ = try rpc.nextInstruction(ledger);fatalError("late delivery")} catch is Failure {}
    }
    precondition(RequestPreset.resolve(draft:"分岐元を図にして。",sources:[],canEdit:false) == .forkVisual)
    print("PASS fork context / question, steering and reply boundaries / no later messages")
    print("PASS steering both agents / cancellation / exact turn / no replay / stale delivery / receipts")
}

private func crashDirectory(_ id:UUID)->URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("takt-crash-"+id.uuidString,isDirectory:true)
}

// Only the dedicated child terminates itself. Keep an unfinished SQLite write
// open to exercise WAL recovery rather than normal close and reopen.
func writeCrashFixture(_ id:UUID)throws {
    let dir = crashDirectory(id)
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
    let url = dir.appendingPathComponent("fixture.sqlite")
    let store = Notebook(url:url)
    let first = try store.history("fixture")
    let ledger = RunLedger(url:url,id:id.uuidString)
    _ = try store.history("fixture",.begin(first.current!,ledger.id,"question",.codex,"fixture-session",false))
    try ledger.bind(HarnessLink(host:"fixture-host",cwd:"/fixture",thread:"thread",turn:"turn"))
    let connection = try Connection(url)
    try ledger.checkpoint("partial")
    try ledger.checkpointCommands([.init(status:.failed,exit:7,duration:25),.init(status:.unknown,exit:nil,duration:nil)])
    try connection.run("BEGIN IMMEDIATE")
    try connection.run("DELETE FROM command_history")
    try connection.run("UPDATE agent_runs SET outcome='completed',draft=''")
    try connection.run("PRAGMA cache_size=1")
    withExtendedLifetime(connection) {
        _ = kill(getpid(),SIGKILL)
        fatalError("fixture process survived")
    }
}

func checkProcessRecovery()throws {
    let id = UUID()
    let dir = crashDirectory(id)
    let writer = Process()
    writer.executableURL = Bundle.main.executableURL
    writer.arguments = ["--crash-fixture",id.uuidString]
    try writer.run()
    writer.waitUntilExit()
    precondition(writer.terminationReason == .uncaughtSignal && writer.terminationStatus == SIGKILL)
    defer {try? FileManager.default.removeItem(at:dir)}
    let url = dir.appendingPathComponent("fixture.sqlite")
    precondition(FileManager.default.fileExists(atPath:url.path+"-wal"))
    let store = Notebook(url:url)
    let state = try store.history("fixture")
    let branch = state.current!
    let run = state.runs[branch.head]!
    precondition(state.messages.map(\.body) == ["question"] && run.id == id.uuidString)
    precondition(run.outcome == "pending" && run.draft == "partial")
    precondition(run.commands == [.init(status:.failed,exit:7,duration:25),.init(status:.unknown,exit:nil,duration:nil)])
    precondition(state.terminalHistory.map(\.id) == [run.id] && run.needsCommandReview)
    precondition(run.commandSummary == "失敗 1 · 状態不明 1")
    let fork = try store.history("fixture",.fork(branch,branch.head,"fork"))
    precondition(fork.terminalHistory.isEmpty && fork.terminalQuestion(runID:run.id) == nil && fork.lastFailedCommandRun == nil)
    precondition(state.lastFailedCommandRun == run.id && state.terminalQuestion(runID:run.id) == branch.head)
    precondition(state.terminalQuestion(runID:"missing") == nil)
    precondition(OperationRequest.parse("コマンドが失敗した会話に戻って",spoken:true).intent == .failedCommand)
    print("PASS terminal history / interrupted writer / failure and unknown / no inherited results")
    do {
        _ = try store.history("fixture",.acknowledgeInterrupted(fork.current!,run.id))
        fatalError("inherited run closed from child")
    } catch is Failure {}
    _ = try store.history("fixture",.select(branch.id))
    let closed = try store.history("fixture",.acknowledgeInterrupted(branch,run.id))
    precondition(closed.runs[branch.head]?.draft == "partial" && closed.runs[branch.head]?.commands == run.commands)
    let link = HarnessLink(host:"fixture-host",cwd:"/fixture",thread:"thread",turn:"turn")
    let reply = try store.history("fixture",.recover(branch,run.id,"fixture-session",link,"answer"))
    precondition(reply.messages.map(\.body) == ["question","answer"])
    precondition(reply.runs[branch.head]?.commands == run.commands)
    do {
        _ = try store.history("fixture",.recover(reply.current!,run.id,"fixture-session",link,"again"))
        fatalError("replayed recovery")
    } catch is Failure {}
    let integrity = try Connection(url).run("PRAGMA integrity_check")
    precondition(integrity == [["ok"]])
    print("PASS killed writer / WAL rollback / command results / single recovery / integrity")
}
