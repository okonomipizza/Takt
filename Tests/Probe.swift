import Foundation
import Security

@main struct Probe {
    static func main() async throws {
        if CommandLine.arguments.count == 5,CommandLine.arguments[1] == "--verify-release-pair" {
            let files = CommandLine.arguments.suffix(2).map{URL(fileURLWithPath:$0)}
            let pair = try ReleaseArchive.inspect(files,expected:CommandLine.arguments[2])
            print("PASS update panel verifier / "+pair.filename)
            return
        }
        if CommandLine.arguments.dropFirst().first == "--validate-release-source" {
            guard CommandLine.arguments.count == 3,ReleaseSource(CommandLine.arguments[2]) != nil else {
                FileHandle.standardError.write(Data("TAKT_RELEASE_REPOSITORY は所有者/リポジトリ形式で指定してください。\n".utf8))
                exit(2)
            }
            return
        }
        if CommandLine.arguments.count == 3,CommandLine.arguments[1] == "--visual-restart",let id = UUID(uuidString:CommandLine.arguments[2]) {
            try checkVisualRestart(id)
            return
        }
        if CommandLine.arguments.count == 3,CommandLine.arguments[1] == "--crash-fixture",
           let id = UUID(uuidString:CommandLine.arguments[2]) {
            try writeCrashFixture(id)
            return
        }
        if CommandLine.arguments.contains("--live-jev-keychain") {
            do {try checkJevKeychain()}
            catch {print("FAIL Jev fixture",error.localizedDescription);exit(1)}
            return
        }
        if CommandLine.arguments.contains("--live-terminal-rebind") {try await checkTerminalRebind();return}
        if CommandLine.arguments.contains("--live-terminal-route") {
            let rex = Rex()
            let snapshot = try await rex.connect()
            let verified = try await rex.verifyAfterWake(snapshot,folder:nil)
            precondition(verified.sameTerminal(as:snapshot))
            print("PASS live Rex wake identity check / no prompt")
            let route = try await rex.terminalRoute(snapshot,folder:nil)
            precondition(route.session == snapshot.session && route.block == snapshot.block && !route.window.isEmpty)
            print("PASS live Rex terminal route / read only / connected apps",route.clients.count)
            return
        }
        if CommandLine.arguments.count == 8,CommandLine.arguments[1] == "--workflow-restart",
           let id = UUID(uuidString:CommandLine.arguments[2]) {
            try checkWorkflowRestart(id)
            return
        }
        if CommandLine.arguments.contains("--live-pi-local") { try await checkLocalHarness(.pi); return }
        if CommandLine.arguments.contains("--live-codex-local") { try await checkLocalHarness(.codex); return }
        if CommandLine.arguments.contains("--live-workflow") {
            try await checkRexWorkflow()
            return
        }
        if CommandLine.arguments.contains("--live-routing") || CommandLine.arguments.contains("--live-remote-files") {
            let rex = Rex()
            do {
                let locals = try await rex.localOptions()
                let hosts = try await rex.hosts()
                print("PASS local server / terminals",locals.count,"registrations",hosts.count)
                guard hosts.count == 1,let host = hosts.first,host.usable else {
                    print("SKIP select a single target in Takt")
                    exit(2)
                }
                let server = try await rex.remote(host)
                guard locals.allSatisfy({$0.host != server.server}),server.terminals.allSatisfy({ t in
                    server.sessions.contains(where:{$0.id == t.session})
                }) else {throw Failure("routing")}
                print("PASS remote",server.routeSummary,"pwd",server.terminals.filter{RemoteFolder.valid($0.path)}.count)
                if CommandLine.arguments.contains("--live-remote-files") {
                    try await rex.checkLiveRemoteFiles(server)
                }
            } catch {
                let reason = error.localizedDescription
                let safe = ["UTF-8","No such file","not found","not exist","exit status","timeout","Permission denied","unknown","拒否","タイムアウト","到達できません","端末を開いて","セッションがありません","一致しません","一意"].first(where:reason.contains)
                let stage = ["サーバー照合","セッション一覧","端末一覧"].first(where:reason.hasPrefix)
                print("FAIL route",stage ?? "unconfirmed",safe ?? "unconfirmed")
                exit(1)
            }
            return
        }
        if CommandLine.arguments.contains("--live-pi-inspect") {
            let rex = Rex()
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
            defer {try? FileManager.default.removeItem(at:root)}
            var stage = "Rex"
            do {
                let session = try await rex.connect().session
                stage = "default"
                let model = try await rex.inspectPiModel(root:root,session:session,remote:nil,model:nil)
                print("PASS Pi local default / no prompt",model.listed ? "listed":"unlisted")
                stage = "explicit"
                let checked = try await rex.inspectPiModel(root:root,session:session,remote:nil,model:model.model)
                precondition(checked.model == model.model && checked.listed == model.listed)
                print("PASS Pi local explicit provider and model / no prompt")
            } catch {
                print("FAIL Pi local",stage,"/ no prompt")
                try? FileManager.default.removeItem(at:root)
                exit(1)
            }
            return
        }
        if CommandLine.arguments.contains("--live-setup") {
            let rex = Rex()
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
            try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
            defer {try? FileManager.default.removeItem(at:root)}
            guard let first = try await rex.localOptions().first else {throw Failure("ローカル端末がありません。")}
            try await rex.selectLocalTerminal(first)
            let target = try await rex.setupTarget(root,remote:nil)
            precondition(target.block == first.block && target.session == first.session)
            for agent in Harness.allCases {
                let report = try await rex.checkSetupAgent(agent,target:target)
                precondition(report.contains("双方向通信") && report.contains(agent == .pi ? "プロバイダー ID":"読み取り専用"))
                print("PASS setup",agent.rawValue,report.contains("0件です") ? "empty catalog":"CLI responded")
            }
            return
        }
        if CommandLine.arguments.contains("--live-diagnostics") {
            let rex = Rex()
            let registrations = try await rex.hosts()
            print("Rex remote registrations",registrations.count,"usable labels",registrations.filter(\.usable).count,"no remote connection attempted")
            for agent in Harness.allCases {
                let report = try await rex.diagnoseLocal(agent)
                precondition(report.contains("双方向通信"))
                print("PASS local diagnostics",agent.rawValue,report.contains("0件です") ? "empty catalog":"connected")
                if agent == .pi {
                    precondition(report.contains("起動モデル") && report.contains("プロバイダー ID"))
                    print("Pi startup",report.contains("一覧にあります") ? "listed":report.contains("一覧にありません") ? "unlisted":"unknown")
                    for line in report.components(separatedBy:"\n") where line.hasPrefix("ollama-cloud · ") {print(line)}
                }
            }
            return
        }
        var silentLog = ExecutionLog()
        precondition(silentLog.terminalSummary(nil,active:true) == "応答待ち")
        silentLog.acknowledge()
        precondition(silentLog.terminalSummary(nil,active:true) == "コマンド記録なし")
        precondition(silentLog.terminalSummary(nil,active:false) == "待機")
        print("PASS terminal waiting / acknowledged without command / idle")
        precondition(Rex.catalogSummary([]).contains("0件"))
        let models = ["ollama-cloud","deepseek"].map { PiModel(["provider":$0,"id":"fixture"])! }
        let summary = Rex.catalogSummary(models)
        precondition(summary.contains("2 件") && summary.contains("ollama-cloud") && summary.contains("deepseek"))
        print("PASS Pi diagnostic / empty catalog / available providers")
        try await checkJevOperations()
        for path in ["a/.env","Keys/Test.PEM","secrets.json","id_ecdsa","credentials/a","a//b","../a","a/b\n"] {
            precondition(!WorkspacePath.allows(path))
        }
        precondition(WorkspacePath.allows("資料/コード.swift") && !WorkspacePath.component("a/b"))
        let mic = Microphone(id:"stable",name:"Fixture",device:14)
        let otherMic = Microphone(id:"other",name:"Fixture",device:15)
        var inventory = InputInventory(devices:[mic,otherMic],defaultID:14)
        precondition(inventory.input("") == mic && inventory.input("other") == otherMic)
        inventory = InputInventory(devices:[otherMic],defaultID:15)
        precondition(inventory.input("") == otherMic && inventory.input("stable") == nil)
        let reconnected = Microphone(id:"stable",name:"Reconnected",device:20)
        inventory = InputInventory(devices:[otherMic,reconnected],defaultID:15)
        precondition(inventory.input("stable") == reconnected && inventory.input("") == otherMic)
        inventory = InputInventory(devices:[mic,reconnected,otherMic],defaultID:14)
        precondition(inventory.input("") == nil && inventory.input("stable") == nil && inventory.devices == [otherMic])
        print("PASS microphone list / unplug / reconnect / default switch / duplicate id")
        let automatic = try Microphone.resolve("",devices:[])
        let chosen = try Microphone.resolve("stable",devices:[otherMic,mic])
        precondition(automatic == nil && chosen == mic)
        try mic.verify(14,devices:[mic])
        try mic.verify(14,devices:[Microphone(id:mic.id,name:"renamed",device:14)])
        do {try mic.verify(14,devices:[Microphone(id:"different",name:mic.name,device:14)]);fatalError("reused input ID")} catch is Failure {}
        let system = try Microphone.systemInput(14,devices:[mic,otherMic])
        precondition(system == mic)
        for devices in [[],[otherMic],[mic,mic],[mic,Microphone(id:"stable",name:"reconnected",device:18)]] {
            do {_ = try Microphone.systemInput(14,devices:devices);fatalError("ambiguous default mic")} catch is Failure {}
        }
        do {try system.verify(15,devices:[mic,otherMic]);fatalError("system mic changed")} catch is Failure {}
        print("PASS default microphone / exact device / changed default / duplicate UID")
        for devices in [[otherMic],[mic,mic],[]] {
            do {_ = try Microphone.resolve("stable",devices:devices);fatalError("missing or ambiguous mic")} catch is Failure {}
        }
        do {try mic.verify(15,devices:[mic,otherMic]);fatalError("changed input")} catch is Failure {}
        print("PASS selected microphone / missing or ambiguous UID / changed audio route")
        if CommandLine.arguments.contains("--inputs") {
            do {
                let list = try Microphone.available()
                print("Core Audio inputs",list.count,"DJI",list.contains{$0.name.localizedCaseInsensitiveContains("DJI")})
                let current = try Microphone.systemInput(Microphone.defaultID(),devices:list)
                print("Default input resolved",list.contains(current),"default DJI",current.name.localizedCaseInsensitiveContains("DJI"))
                for _ in 0..<3 {
                    let watch = Task { @MainActor in
                        var received = false
                        await InputInventory.observe {
                            if InputInventory.read().standard == current {received = true}
                        }
                        return received
                    }
                    try await Task.sleep(for:.milliseconds(350))
                    watch.cancel()
                    guard await watch.value else {throw Failure("入力機器の監視を確認できません。")}
                }
                print("PASS microphone observer / initial default / cancellation / reopen x3")
            } catch {
                print("Default input unavailable:",error.localizedDescription)
                exit(1)
            }
            return
        }
        try checkAgentEvents()
        try await checkTerminalChooser()
        try checkReleases()
        try checkExecutionLog()
        try checkVoiceTarget()
        try checkArtifacts()
        let fixturePatch = "--- a\n+++ b\n@@ -4,2 +4,3 @@\n 日本語\n-a\n+b\n+c\n@@ -10 +11,0 @@\n-d\n"
        let rows = PatchRow.parse(fixturePatch)
        precondition(rows.count == 6 && rows[2].left?.number == 5 && rows[2].right?.text == "b")
        precondition(rows[3].left == nil && rows[3].right?.number == 6 && rows[5].left?.number == 10)
        precondition(PatchRow.parse("Binary files differ").isEmpty)
        let lines = LineIndex("日🌙\r\n\n終")
        precondition(lines.starts == [0,5,6] && lines.line(at:4) == 0 && lines.line(at:6) == 2)
        precondition(lines.selection(1,0) == NSRange(location:0,length:6))
        precondition(LineIndex("").selection(0,0) == nil)
        let paired = "\n変更前 HEAD 5 行目\na\n変更後 作業ツリー 5–6 行目\nb\nc"
        precondition(PatchSelection(right:true,anchor:3,end:2).excerpt(path:"A",rows:rows) == "A [Diff 選択 · 作業ツリー]"+paired)
        precondition(PatchSelection(right:false,anchor:2,end:3).excerpt(path:"A",rows:rows) == "A [Diff 選択 · HEAD]"+paired)
        func unified(_ value:String)->String? {
            PatchSelection.unified(path:"A",text:fixturePatch,range:fixturePatch.range(of:value)!,rows:rows)
        }
        precondition(unified("+b\n+c\n") == "A [Diff 選択 · 作業ツリー · 表示 6–7 行目]"+paired)
        precondition(unified("-a\n+b\n+c") == "A [Diff 選択 · 両側 · 表示 5–7 行目]"+paired)
        precondition(unified("+c")?.contains("変更前 HEAD · 対応行なし") == true)
        precondition(unified("-d")?.contains("変更後 作業ツリー · 対応行なし") == true)
        precondition(unified("--- a") == nil && unified("+c\n@@ -10 +11,0 @@\n-d") == nil)
        precondition(PatchSelection(right:false,anchor:2,end:5).excerpt(path:"A",rows:rows) == nil)
        for size in [2000,2001] {
            for oldLong in [true,false] {
                let long = String(repeating:"月",count:size)
                let patch = "@@ -7 +7 @@\n-"+(oldLong ? long:"old")+"\n+"+(oldLong ? "new":long)+"\n"
                let parsed = PatchRow.parse(patch)
                let expected:Set<Int> = size == 2000 ? [7] : []
                let unified = PatchSelection.unifiedRows(path:"A",text:patch,range:patch.startIndex..<patch.endIndex,rows:parsed)!
                precondition(unified.lines == expected && unified.text.contains("読み取り専用") == expected.isEmpty)
                for right in [true,false] {
                    let split = PatchSelection(right:right,anchor:1,end:1).splitRows(path:"A",rows:parsed)!
                    precondition(split.lines == expected && split.text.contains("読み取り専用") == expected.isEmpty)
                    let source = QuoteSource(path:"A",diff:true,content:patch,selectedLines:split.lines)
                    precondition(source.allowsProposal == !expected.isEmpty)
                    precondition(EditScope([source]).targets.isEmpty == expected.isEmpty)
                }
            }
        }
        let explain = OperationRequest.parse("２行目から３行目までを説明してください。",spoken:true)
        precondition(explain.intent == .explainLines && NumberedSelection.explanation(explain.name)?.last == 3)
        for bad in ["3行目を説明して送って","1行目を解説しないで","3行目から2行目を説明して","全行を説明して"] {
            precondition(NumberedSelection.explanation(bad) == nil)
        }
        for phrase in ["３行目から６行目までを図で説明して。","変更前の2行目を図解してください","表示の4行目を図にして"] {
            precondition(OperationRequest.parse(phrase,spoken:true).intent == .explainLines)
            precondition(RequestPreset.resolve(draft:"補足\n"+phrase,sources:[],canEdit:true) == .visual)
        }
        for phrase in ["1行目を説明して","1行目を図解しないで","1行目を図解して送信","5行目から3行目を図にして","1行目を図解して\n取り消し"] {
            precondition(!RequestPreset.requestsLineDiagram(phrase))
        }
        let spokenEdit = NumberedSelection.edit("変更後の六行目だけ修正して。")
        precondition(spokenEdit?.first == 6 && spokenEdit?.last == 6 && spokenEdit?.source == .worktree)
        let spokenDiagram = NumberedSelection.diagram("十二行目から十八行目を図で説明して")
        precondition(spokenDiagram?.first == 12 && spokenDiagram?.last == 18)
        precondition(NumberedSelection("百一行目から１０５行目を選択")?.first == 101)
        for bad in ["一 二","一二","二十十","０","零","1 2","２十","十億"] {
            for suffix in ["行目を選択","行目を図解して","行目だけ修正して"] {
                let action = OperationRequest.parse(bad+suffix,spoken:true)
                precondition(!action.intent.requiresLocalLines,"invalid line: "+bad)
            }
        }
        print("PASS spoken Japanese line numbers / selection / diagram / edit / separated digits and invalid units")
        let spokenLines = OperationRequest.parse(" ２行目から ３行目までを選択して。",spoken:true)
        precondition(spokenLines.intent == .selectLines)
        let sourceLines = "先頭\r\n🌙\r\n末尾"
        let numbered = NumberedSelection(spokenLines.name)!
        let span = try numbered.range(in:sourceLines,diff:false)
        precondition(sourceLines[span] == "🌙\r\n末尾")
        precondition((try? numbered.range(in:sourceLines,diff:true)) == nil)
        precondition((try? numbered.split(in:rows)) == nil)
        let changedRows = try NumberedSelection("変更後の5行目から6行目を選択して")!.split(in:rows)
        precondition(changedRows.right && changedRows.range == 2...3)
        precondition((try? NumberedSelection("変更前の5行から10行を選択")!.split(in:rows)) == nil)
        precondition((try? NumberedSelection("表示の4行目を選択")!.range(in:sourceLines,diff:true)) == nil)
        for bad in ["0行を選択","4行から2行を選択","5行を選択して送信","1行を選択しないで"] {
            precondition(OperationRequest.parse(bad,spoken:true).intent != .selectLines)
        }
        let unifiedPatch = "@@ -12,4 +32,4 @@\n same\n-old A\n-old B\n+new A\n+new B\n end\n@@ -45 +78 @@\n-extra\n+last"
        for (phrase,expected) in [("変更前の13行目を選択","-old A\n"),("変更後の34行目を選択","+new B\n"),
                                  ("変更後の33行目から34行目を選択","+new A\n+new B\n")] {
            let range = try NumberedSelection(phrase)!.range(in:unifiedPatch,diff:true)
            precondition(unifiedPatch[range] == expected)
        }
        for invalid in ["変更後の32行目から33行目を選択","変更前の14行目から15行目を選択","変更後の35行目から78行目を選択"] {
            precondition((try? NumberedSelection(invalid)!.range(in:unifiedPatch,diff:true)) == nil)
        }
        print("PASS unified numbered selection / shifted lines / paired replacement / refuse excess and gaps")
        print("PASS numbered selection / spoken / code / CRLF / emoji / split sides / gaps / bounds")
        let firstDiff = try PatchSelection.navigate(.nextDiffLine,from:nil,rows:rows)
        let extendedDiff = try PatchSelection.navigate(.extendDiffDown,from:firstDiff,rows:rows)
        let addedDiff = try PatchSelection.navigate(.nextDiffLine,from:extendedDiff,rows:rows)
        let deletedDiff = try PatchSelection.navigate(.nextDiffLine,from:addedDiff,rows:rows)
        precondition(firstDiff.right && extendedDiff.range == 1...2 && addedDiff.end == 3)
        precondition(!deletedDiff.right && deletedDiff.end == 5)
        precondition((try? PatchSelection.navigate(.extendDiffDown,from:addedDiff,rows:rows)) == nil)
        precondition((try? PatchSelection.navigate(.selectWorktree,from:deletedDiff,rows:rows)) == nil)
        precondition((try? PatchSelection.navigate(.previousDiffLine,from:firstDiff,rows:rows)) == nil)
        let backward = try PatchSelection.navigate(.extendDiffUp,from:addedDiff,rows:rows)
        let headOnly = try PatchSelection.navigate(.selectHead,from:backward,rows:rows)
        precondition(backward.range == 2...3 && headOnly.range == 2...2 && !headOnly.right)
        print("PASS split navigation / selection / omitted gap / one-sided row / backward")
        let deletedPair = PatchSelection(right:false,anchor:5,end:5).splitRows(path:"A",rows:rows)!
        var deletedTray = ContextTray()
        deletedTray.add("old",pinned:true,source:QuoteSource(path:"A",diff:true,content:"old",selectedLines:[10]))
        let deletedSource = QuoteSource(path:"A",diff:true,content:fixturePatch,selectedLines:deletedPair.lines)
        try deletedTray.replaceOutdated(with:.init(text:deletedPair.text,pinned:false,source:deletedSource))
        precondition(deletedTray.items[0].pinned && deletedPair.lines.isEmpty)
        precondition(EditScope([deletedTray.items[0].source!]).targets.isEmpty)
        var legacy = ContextTray()
        let oldSource = QuoteSource(path:"A",diff:true,content:"old",selectedLines:[1,2])
        legacy.add("A [Diff 選択 · HEAD]\n変更前 HEAD 1–2 行目\nold\n…（抜粋）\n変更後 作業ツリー 1 行目\nnew",pinned:true,source:oldSource)
        precondition(legacy.requestSources.first?.selectedLines == [] && legacy.requestSources.first?.matches("old") == true)
        precondition(legacy.items.first?.source == oldSource && EditScope(legacy.requestSources).targets.isEmpty)
        print("PASS legacy Diff / keep pinned draft and digest / no excerpt edit")
        print("PASS Diff edit scope / paired excerpts / HEAD and working tree / 2000-character boundary")
        let anchor = PatchSelection.clicked(3,right:true,extending:false,from:nil)
        let extended = PatchSelection.clicked(2,right:true,extending:true,from:anchor)
        precondition(extended.range == 2...3 && extended.excerpt(path:"A",rows:rows)?.hasSuffix(paired) == true)
        precondition(PatchSelection.clicked(2,right:false,extending:true,from:anchor).range == 2...2)
        print("PASS split Diff / pointer-only range / side isolation")
        print("PASS UTF16 line index / CRLF / reversed range / split diff citation")
        print("PASS paired hunks / insertion / deletion / binary")
        for (choice,score,expected) in [("diff",0.98,TaktIntent.diff),("unknown",0.99,.unknown),("delete",0.98,.unknown),("settings",0.4,.unknown)] {
            let reply = try JSONSerialization.data(withJSONObject:["answers":["intent":["choice":choice,"type":"choice","confidence":score]]])
            let actual = try JevClient.parse(reply)
            precondition(actual == expected)
        }
        let request = try JevClient.payload(model:"jev-latest",text:"差分")
        let json = try JSONSerialization.jsonObject(with:request) as? [String:Any]
        precondition(json?["state"] as? String == "差分" && json?.count == 3)
        precondition(TaktIntent.local("設定を開いて") == .settings)
        print("PASS Jev request / local intent / unknown and low confidence")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        try checkLibrary(dir)
        try checkVisualRestart()
        try checkBackups(dir)
        try await checkJevTransport()
        try checkEvaluation(dir)
        try await checkRemote(dir)
        if CommandLine.arguments.contains("--live-git") {try await checkLiveGit(dir)}
        try checkReview(dir)
        try checkRunHistory(dir)
        try checkProcessRecovery()
        let notes = Notebook(url:dir.appendingPathComponent("test.db"))
        _ = try notes.read("a",adding:"選択 '試験'")
        let one = try notes.read("a"), zero = try notes.read("b")
        precondition(one.first?.body == "選択 '試験'" && zero.isEmpty)
        do {
            _ = try Rex.checked(dir.deletingLastPathComponent(),in:dir)
            fatalError("scope check")
        } catch is Failure {}
        print("PASS SQLite / workspace scope")
        let initial = try notes.history("a")
        precondition(initial.messages.map(\.body) == ["選択 '試験'"])
        let b = try notes.history("a",.append(initial.current!,"B","memo"))
        let c = try notes.history("a",.append(b.current!,"C","memo"))
        let fork = try notes.history("a",.fork(c.current!,b.messages.last!.id,"補足"))
        let d = try notes.history("a",.append(fork.current!,"D","memo"))
        precondition(d.messages.map(\.body) == ["選択 '試験'","B","D"])
        do {
            _ = try notes.history("a",.merge(d.current!,b.current!,"stale"))
            fatalError("stale merge")
        } catch is Failure {}
        let e = try notes.history("a",.merge(d.current!,c.current!,"E"))
        precondition(e.messages.map(\.body) == ["選択 '試験'","B","C","E"])
        _ = try notes.history("a",.select(d.current!.id))
        do {
            _ = try notes.history("a",.merge(d.current!,e.current!,"again"))
            fatalError("duplicate merge")
        } catch is Failure {}
        let reopened = try Notebook(url:notes.url).history("a")
        let other = try notes.history("b")
        precondition(reopened.messages.map(\.id) == d.messages.map(\.id) && other.messages.isEmpty)
        print("PASS legacy import / fork / stale and duplicate merge / reopen / isolation")
        guard CommandLine.arguments.contains("--live") else { return }
        let rex = Rex()
        let root = URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        do {
            if CommandLine.arguments.contains("--agents") {
                var failed = false
                for agent in Harness.allCases {
                    do {
                        print(agent.rawValue,try await rex.probeHarness(agent))
                        let connection = try await rex.connect()
                        _ = try await rex.ask(agent,root:dir,session:connection.session,prompt:nil){_,_ in}
                        if agent == .codex {
                            _ = try await rex.ask(agent,root:dir,session:connection.session,prompt:nil,editing:true){_,_ in}
                            print("PASS read-only / manual reviewer / on-request")
                        }
                        if agent == .pi {
                            let models = try await rex.piModels(root:dir,session:connection.session,remote:nil)
                            print("PASS Pi catalog",models.count,"DeepSeek",models.contains{$0.provider.lowercased().contains("deepseek")},"Ollama",models.contains{$0.provider.lowercased().contains("ollama")})
                        }
                        print("PASS",agent.rawValue,"duplex setup")
                    }
                    catch { failed = true; print(error.localizedDescription) }
                }
                if failed {exit(1)}
            }
            let snap = try await rex.connect()
            let entries = try await rex.list(root,root:root,block:snap.block)
            let file = root.appendingPathComponent("README.md")
            let body = try await rex.text(file,root:root)
            let same = try String(contentsOf:file,encoding:.utf8) == body
            precondition(same && entries.contains { $0.name == "README.md" && $0.file == true })
            if let index = CommandLine.arguments.firstIndex(of:"--fixture") {
                let base = URL(fileURLWithPath:CommandLine.arguments[index+1])
                let file = base.appendingPathComponent("日本語 file.txt")
                let patch = try await rex.diff(file,root:base,session:snap.session)
                precondition(patch.contains("-旧行") && patch.contains("+新行"))
                let fresh = base.appendingPathComponent("新規 file.txt")
                let added = try await rex.diff(fresh,root:base,session:snap.session)
                precondition(added.hasPrefix("未追跡ファイル") && added.contains("+新規行"))
                print("PASS Rex untracked file")
                print("PASS Git HEAD diff with spaces and Japanese")
            }
            print("PASS Rex local / list_dir / UTF-8 copy")
        } catch { print(error.localizedDescription); exit(1) }
    }
}

@MainActor private func checkJevOperations() async throws {
    let deletion = "試作のワークスペースを削除して"
    for busy in [true,false] {
        let incomplete = CommandTranscript.state(input:deletion,transcript:deletion,busy:busy,finalized:false,reviewed:false)
        precondition(!incomplete.ready && incomplete.parse(deletion).intent == .unknown)
        precondition(incomplete.parse("差分を見せて").intent == .unknown)
    }
    let reviewed = CommandTranscript.state(input:deletion,transcript:deletion,busy:false,finalized:false,reviewed:true)
    precondition(reviewed.ready && reviewed.parse(deletion).intent == .unknown)
    precondition(reviewed.parse("差分を見せて").intent == .diff)
    let final = CommandTranscript.state(input:deletion,transcript:deletion,busy:false,finalized:true,reviewed:false)
    precondition(final.parse(deletion).intent == .removeSpace)
    let edited = CommandTranscript.state(input:deletion,transcript:"別の文",busy:false,finalized:true,reviewed:false)
    precondition(edited.parse(deletion).intent == .unknown)
    print("PASS command transcript / pending and timeout / manual review / voice-only action")
    precondition(JevKey.Presence(status:errSecSuccess) == .saved)
    precondition(JevKey.Presence(status:errSecItemNotFound) == .missing)
    precondition(JevKey.Presence(status:errSecInteractionNotAllowed) == .unavailable)
    precondition(JevKey.query[kSecReturnData as String] == nil)
    print("PASS Jev Keychain status / absent / saved / unavailable / no data requested")
    let sample = JevSample.examples[0]
    func classify(_ choice:String,_ score:Double)throws -> JevClient.Decision {
        let payload = try JSONSerialization.data(withJSONObject:["answers":["intent":["choice":choice,"confidence":score,"type":"choice"]]])
        return try JevClient.decision(payload)
    }
    let preview = try JevClient.payload(model:"fixture",text:"変更した範囲を見たい")
    _ = try await JevSample(text:"変更した範囲を見たい").check(model:"fixture"){sent in
        precondition(preview == sent)
        return Data(#"{"answers":{"intent":{"choice":"diff","type":"choice","confidence":0.95}}}"#.utf8)
    }
    let envelope = try JSONSerialization.jsonObject(with:preview) as! [String:Any]
    let question = (envelope["questions"] as! [String:[String:Any]])["intent"]!
    let criteria = question["criteria"] as! [String:String]
    for action in [TaktIntent.selectLines,.explainLines,.editLines,.removeSpace,.removeSession] {
        let decision = try classify(action.rawValue,1)
        precondition(criteria[action.rawValue] == nil && decision.intent == .unknown)
    }
    precondition(criteria["diff"] != nil && criteria["unknown"] != nil)
    print("PASS Jev request preview / deterministic JSON / exclude local-only actions")
    let held = try classify("diff",0.8499)
    let accepted = try classify("diff",0.85)
    let blocked = try classify("removeSpace",1)
    let malformed = try classify("diff",1.1)
    precondition(held.intent == .unknown && held.detail.contains("84%"))
    precondition(held.suggestion == .diff && blocked.suggestion == nil && malformed.suggestion == nil)
    let hints = OperationHints(filesVisible:true,hasFile:true,inBranch:true,hasSelection:true,hasDiff:true)
    for (text,expected) in [("左のファイル一覧がちょっと邪魔",TaktIntent.hideFiles),("さっき変更したところを並べて見たい",.expandDiff),("そろそろ本筋に戻りたい",.mainBranch),("ちょっと寄り道したい",.fork),("さっきこけたやつ見たい",.failedJob),("サブン見せてもらえる？",.diff)] {
        let choices=hints.choices(text)
        precondition(choices.first == expected && choices.count <= 3 && Set(choices).count == choices.count)
    }
    precondition(hints.choices("セッションを削除して",model:.removeSession).isEmpty)
    precondition(hints.choices("差分を表示しないで",model:.diff).isEmpty)
    precondition(hints.choices("あれ",model:.editLines).isEmpty)
    precondition(hints.choices("あれ",model:held.suggestion) == [.diff,.expandDiff])
    precondition(!OperationHints(hasFile:false).choices("差分を並べて").contains(.expandDiff))
    print("PASS ranked operation suggestions / paraphrases / screen context / no destructive guesses")
    precondition(accepted.intent == .diff && accepted.detail.contains("85%"))
    precondition(blocked.intent == .unknown && blocked.detail.contains("削除"))
    precondition(malformed.intent == .unknown && malformed.detail.contains("未対応"))
    precondition(OperationRequest.parse("差分を見せて",spoken:true).intent == .diff)
    print("PASS Jev explanations / threshold / excluded actions / invalid confidence")
    let report = try await sample.check(model:"fixture"){data in
        let json = try JSONSerialization.jsonObject(with:data) as! [String:Any]
        precondition(Set(json.keys) == ["state","model","questions"] && json["state"] as? String == sample.text && json["model"] as? String == "fixture")
        return Data(#"{"answers":{"intent":{"choice":"diff","type":"choice","confidence":0.99}}}"#.utf8)
    }
    precondition(report.contains("想定と一致"))
    for (name,count) in [("jev-v1",120),("unsafe\nheading",120),("jev-v1",-1)] {
        let envelope = try JSONSerialization.data(withJSONObject:["model":name,"usage":["input_tokens":count,"output_tokens":0],
            "answers":["intent":["choice":"diff","type":"choice","confidence":0.99]]])
        let answer = try JevClient.decision(envelope)
        let test = try sample.outcome(envelope)
        let show = name == "jev-v1" && count == 120
        precondition(answer.intent == .diff && answer.detail.contains("応答モデル · jev-v1") == show)
        precondition(test.contains("入力 120 / 出力 0") == show && !test.contains("unsafe"))
    }
    print("PASS Jev receipt / actual model / tokens / malformed metadata ignored")
    let wrong = try sample.outcome(Data(#"{"answers":{"intent":{"choice":"code","type":"choice","confidence":0.99}}}"#.utf8))
    let low = try sample.outcome(Data(#"{"answers":{"intent":{"choice":"diff","type":"choice","confidence":0.1}}}"#.utf8))
    precondition(wrong.contains("異なります") && low.contains("保留"))
    print("PASS Jev sample / fixed payload / intended and unexpected answers / low confidence")
    let ambiguous = JevSample.examples[2]
    for choice in ["unknown","removeSpace","unsupported"] {
        let reply = try JSONSerialization.data(withJSONObject:["answers":["intent":["type":"choice","confidence":1,"choice":choice]]])
        let outcome = try ambiguous.outcome(reply)
        precondition(outcome.contains("想定どおり") == (choice == "unknown"))
    }
    let custom = JevSample(text:"差分を見せて")
    precondition(custom.localTitle == TaktIntent.diff.title && custom.expected == nil)
    let customReport = try await custom.check(model:"fixture"){data in
        let json = try JSONSerialization.jsonObject(with:data) as! [String:Any]
        precondition(json["state"] as? String == custom.text && json.count == 3)
        return Data(#"{"answers":{"intent":{"choice":"diff","type":"choice","confidence":0.94}}}"#.utf8)
    }
    precondition(customReport.contains("94%") && customReport.contains("実行なし") && !customReport.contains("想定"))
    for text in ["　 ",String(repeating:"あ",count:501)] {
        do {
            _ = try await JevSample(text:text).check(model:"fixture"){_ in fatalError("invalid text sent")}
            fatalError("invalid test")
        } catch is Failure {}
    }
    print("PASS Jev custom dry run / local comparison / explicit unknown / rejected input never sent")
    let operation = JevOperation()
    var selection:TaktIntent = .unknown
    var failures:[String] = []
    let late = AsyncStream<TaktIntent>.makeStream()
    let delayed = Task<TaktIntent,Never> {
        for await result in late.stream {return result}
        return .unknown
    }
    operation.start(timeout:.milliseconds(30),work:{await delayed.value},
                    success:{selection=$0},failure:{failures.append($0)})
    let limit = ContinuousClock.now.advanced(by:.seconds(2))
    while operation.waiting && ContinuousClock.now < limit {try await Task.sleep(for:.milliseconds(5))}
    precondition(!operation.waiting && failures.count == 1 && failures[0].contains("時間内"))
    selection = .preview
    late.continuation.yield(.diff)
    late.continuation.finish()
    _ = await delayed.value
    try await Task.sleep(for:.milliseconds(20))
    precondition(selection == .preview && failures.count == 1)
    operation.start(work:{try await Task.sleep(for:.seconds(3));return TaktIntent.settings},
                    success:{selection=$0},failure:{failures.append($0)})
    operation.cancel()
    operation.start(work:{TaktIntent.code},success:{selection=$0},failure:{failures.append($0)})
    for _ in 0..<100 where operation.waiting {try await Task.sleep(for:.milliseconds(5))}
    precondition(selection == .code && !operation.waiting && failures.count == 1)
    for code in [301,401,403,429,500] {
        do {try JevClient.checkHTTP(code);fatalError("accepted HTTP error")} catch is Failure {}
    }
    try JevClient.checkHTTP(200)
    for choice in ["removeSpace","removeSession"] {
        let response = try JSONSerialization.data(withJSONObject:["answers":["intent":["choice":choice,"type":"choice","confidence":1]]])
        let intent = try JevClient.parse(response)
        precondition(intent == .unknown)
    }
    print("PASS Jev timeout / late reply ignored / cancel and retry / HTTP errors / delete refusal")
}

private func checkTerminalRebind() async throws {
    struct Created:Decodable {let block_ids:[String]}
    let rex = Rex()
    let original = try await rex.connect()
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true).resolvingSymlinksInPath()
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
    defer {try? FileManager.default.removeItem(at:root)}
    let db = Notebook(url:root.appendingPathComponent("test.sqlite"))
    let session = try db.library(.add(root.path)).current!
    // Each background task exits on its own marker's removal or after 60 seconds.
    func launch(_ name:String) async throws -> Snapshot {
        let marker = root.appendingPathComponent(name)
        try Data().write(to:marker)
        let data = try await rex.call(["run","-s",original.session,"--shell=none","--focus=false","--json","--",
            "/bin/sh","-c",#"i=0; while test -f "$1" && test "$i" -lt 60; do sleep 1; i=$((i+1)); done"#,"takt",marker.path])
        let ids = try JSONDecoder().decode(Created.self,from:data).block_ids
        guard ids.count == 1,ids[0] != original.block,
              let result = try await rex.localOptions().first(where:{$0.session == original.session && $0.host == original.host && $0.block == ids[0]})
        else {throw Failure("一時端末が見つかりません。")}
        return result
    }
    func release(_ name:String,_ terminal:Snapshot) async throws {
        try FileManager.default.removeItem(at:root.appendingPathComponent(name))
        for _ in 0..<12 {
            try await Task.sleep(for:.milliseconds(250))
            let options = try await rex.localOptions()
            if !options.contains(where:{$0.sameTerminal(as:terminal)}) {return}
        }
        throw Failure("一時端末が終了していません。")
    }
    let first = try await launch("first")
    let second = try await launch("second")
    guard !first.sameTerminal(as:second) else {throw Failure("一時端末が重複しています。")}
    let guide = Rex()
    try await guide.selectLocalTerminal(first)
    let target = try await guide.setupTarget(root,remote:nil)
    let bound = try await rex.connectWorkspace(store:db,session:session,opening:target)
    precondition(bound.sameTerminal(as:first))
    try await release("first",first)
    do {
        _ = try await rex.connectWorkspace(store:db,session:session)
        throw Failure("切断した端末から自動で切り替わりました。")
    } catch let error as Failure {
        guard error.localizedDescription.contains("選択済み") else {throw error}
    }
    let retained = try db.localTerminal(session)
    precondition(retained?.sameTerminal(as:first) == true)
    try await guide.selectLocalTerminal(second)
    let next = try await guide.setupTarget(root,remote:nil)
    let rebound = try await rex.connectWorkspace(store:db,session:session,opening:next)
    let restored = try await Rex().connectWorkspace(store:Notebook(url:db.url),session:session)
    precondition(rebound.sameTerminal(as:second) && restored.sameTerminal(as:second))
    try await release("second",second)
    _ = try await rex.verifyAfterWake(original,folder:nil)
    print("PASS live Rex / temporary terminal exit / no fallback / explicit rebind / reopen SQLite / temporary panes released")
}

private func checkJevKeychain() throws {
    let prefix = "local.takt.fixture.jev."
    guard let service = JevKey.query[kSecAttrService as String] as? String,
          service.hasPrefix(prefix),UUID(uuidString:String(service.dropFirst(prefix.count))) != nil,
          JevKey.presence() == .missing else {throw Failure("テスト用の保存先を確認できません。")}
    let first = JevTrial(key:"fixture-first",model:"model-a")
    let second = JevTrial(key:"fixture-second",model:"model-b")
    let model = try first.save(current:"",replacing:false,store:JevKey.store)
    var cleanup = true
    defer {if cleanup {try? JevKey.remove()}}
    guard model == "model-a",JevKey.presence() == .saved,try JevKey.read() == first.key else {
        throw Failure("保存結果が一致しません。")
    }
    do {
        _ = try second.save(current:model,replacing:false,store:JevKey.store)
        throw Failure("確認なしの上書きが成立しました。")
    } catch let failure as Failure where failure.localizedDescription.contains("すでにキー") {}
    guard try JevKey.read() == first.key else {throw Failure("保存内容が変わりました。")}
    let changed = try second.save(current:model,replacing:true,store:JevKey.store)
    guard changed == "model-b",try JevKey.read() == second.key else {throw Failure("置換結果が一致しません。")}
    try JevKey.remove()
    cleanup = false
    guard JevKey.presence() == .missing else {throw Failure("削除結果を確認できません。")}
    print("PASS Jev isolated Keychain / save / duplicate refused / replace / read / delete")
}
