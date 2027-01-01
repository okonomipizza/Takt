import CoreGraphics
import Foundation

func checkAgentEvents() throws {
    func packet(_ text:String) -> Data {Data(text.utf8)}
    var resume = AgentProtocol(.codex,cwd:"/tmp",prompt:"続き")
    resume.saveHost = "host"
    resume.previous = HarnessLink(host:"host",cwd:"/tmp",thread:"A",turn:"T")
    let handshake = try resume.receive(packet(#"{"id":1,"result":{"userAgent":"fixture"}}"#))
    precondition(handshake[1].contains("resume") && !handshake[1].contains("ephemeral"))
    let response = #"{"id":2,"result":{"thread":{"id":"A","ephemeral":false,"cwd":"/tmp","turns":[{"id":"T","status":"completed"}]},"cwd":"/tmp","approvalPolicy":"never","sandbox":{"type":"readOnly","networkAccess":false}}}"#
    do {
        _ = try resume.receive(packet(response.replacingOccurrences(of:"T",with:"X")))
        preconditionFailure("changed thread")
    } catch is Failure {}
    for invalid in [response.replacingOccurrences(of:"readOnly",with:"workspaceWrite"),
                    response.replacingOccurrences(of:"never",with:"on-request"),
                    response.replacingOccurrences(of:"false",with:"true")] {
        var scoped = AgentProtocol(.codex,cwd:"/tmp",prompt:"ここだけ")
        scoped.requireReadOnly = true
        _ = try scoped.receive(packet(#"{"id":1,"result":{"userAgent":"fixture"}}"#))
        do {
            _ = try scoped.receive(packet(invalid))
            preconditionFailure("unverified scope")
        } catch is Failure {}
    }
    print("PASS scoped Codex / read-only policy required before prompt")
    let next = try resume.receive(packet(response))
    precondition(next.count == 1 && next[0].contains("続き"))
    let recovery = HarnessLink(host:"host",cwd:"/tmp",thread:"A",turn:"T")
    let saved = #"{"id":2,"result":{"thread":{"id":"A","ephemeral":false,"cwd":"/tmp","turns":[{"id":"T","status":"completed","items":[{"type":"agentMessage","text":"復帰"}]},{"id":"U","status":"completed","items":[{"type":"agentMessage","text":"別件"}]}]}}}"#
    for invalid in ["","inProgress","other","wrongTurn","duplicate"] {
        var reader = AgentProtocol(.codex,cwd:"/tmp",prompt:nil)
        reader.recovery = recovery
        let frames = try reader.receive(packet(#"{"id":1,"result":{"userAgent":"fixture"}}"#))
        precondition(frames.count == 2 && frames[1].contains("read") && !frames.joined().contains("start"))
        var input = saved
        if invalid == "inProgress" {input = saved.replacingOccurrences(of:"completed",with:"inProgress")}
        if invalid == "other" {input = saved.replacingOccurrences(of:"/tmp",with:"/else")}
        if invalid == "wrongTurn" {input = saved.replacingOccurrences(of:"T",with:"X")}
        if invalid == "duplicate" {input = saved.replacingOccurrences(of:"U",with:"T")}
        do {
            let output = try reader.receive(packet(input))
            precondition(invalid.isEmpty && output.isEmpty && reader.done && reader.answer == "復帰")
        } catch is Failure {precondition(!invalid.isEmpty)}
    }
    for remote in [false,true] {
        var reader = AgentProtocol(.codex,cwd:"/tmp",prompt:nil,remote:remote)
        reader.recovery = recovery
        _ = try reader.receive(packet(#"{"id":1,"result":{"userAgent":"fixture"}}"#))
        do {
            _ = try reader.receive(packet(saved.replacingOccurrences(of:"/tmp",with:"/private/tmp")))
            precondition(!remote && reader.done && reader.answer == "復帰")
        } catch is Failure {precondition(remote)}
    }
    print("PASS Codex thread/read only / exact completed turn / mismatch and duplicate refusal")
    precondition(!resume.log.accepted)
    _ = try resume.receive(packet(#"{"id":3,"result":{"turn":{"id":"next"}}}"#))
    precondition(resume.log.accepted && resume.answer.isEmpty)
    let feedback = VoiceFeedback.conversation(running:true,accepted:resume.log.accepted,approval:true,error:false)
    precondition(feedback.signals == [.off,.confirmed,.working,.off])
    precondition(VoiceFeedback.conversation(running:true,accepted:false,approval:false,error:false).sending == .working)
    precondition(VoiceFeedback.heartbeat(0.58) > 0.99 && VoiceFeedback.heartbeat(1.33) > 0.99)
    precondition(VoiceFeedback.heartbeat(2.7) < 0.08 && VoiceFeedback.heartbeat(3.78) > 0.99)
    var codex = AgentProtocol(.codex,cwd:"/tmp",prompt:"日本語\n引用")
    let setup = try codex.receive(packet(#"{"id":1,"result":{"userAgent":"fixture"}}"#))
    precondition(setup.count == 2 && setup[1].contains("read-only"))
    let request = try codex.receive(packet(#"{"id":2,"result":{"thread":{"id":"A"}}}"#))
    let decoded = try JSONSerialization.jsonObject(with:packet(request[0])) as! [String:Any]
    let params = decoded["params"] as! [String:Any]
    let input = params["input"] as! [[String:String]]
    precondition(input[0]["text"] == "日本語\n引用")
    _ = try codex.receive(packet(#"{"method":"item/agentMessage/delta","params":{"threadId":"B","delta":"異なる回答"}}"#))
    _ = try codex.receive(packet(#"{"method":"item/agentMessage/delta","params":{"threadId":"A","delta":"途中"}}"#))
    precondition(codex.answer == "途中" && !codex.done)
    _ = try codex.receive(packet(#"{"method":"item/started","params":{"threadId":"B","item":{"type":"commandExecution","id":"other","status":"inProgress"}}}"#))
    precondition(codex.log.entries.isEmpty)
    _ = try codex.receive(packet(#"{"method":"item/started","params":{"threadId":"A","item":{"type":"commandExecution","command":"swift test","id":"1","status":"inProgress"}}}"#))
    _ = try codex.receive(packet(#"{"method":"item/commandExecution/outputDelta","params":{"threadId":"A","itemId":"1","delta":"test"}} "#))
    precondition(codex.log.latest?.output == "test")
    let denial = try codex.receive(packet(#"{"method":"item/commandExecution/requestApproval","id":88,"params":{}}"#))
    precondition(denial.first?.contains("error") == true)
    _ = try codex.receive(packet(#"{"method":"item/completed","params":{"threadId":"A","item":{"type":"agentMessage","text":"完成"}}}"#))
    _ = try codex.receive(packet(#"{"method":"turn/completed","params":{"threadId":"A","turn":{"status":"completed"}}}"#))
    precondition(codex.done && codex.answer == "完成")
    var catalog = AgentProtocol(.pi,cwd:"/tmp",prompt:nil)
    catalog.selection = .catalog
    let handshakePi = #"{"type":"response","id":"takt","command":"get_state","success":true,"data":{"model":{"provider":"deepseek","id":"fixture"}}}"#
    let listing = try catalog.receive(packet(handshakePi))
    precondition(listing.first?.contains("get_available_models") == true)
    _ = try catalog.receive(packet(#"{"type":"response","id":"models","command":"get_available_models","success":true,"data":{"models":[{"provider":"deepseek","id":"fixture","headers":{"unused":"discard"}},{"provider":"deepseek","id":"fixture"},{"provider":"ollama-cloud","id":"demo:cloud"},{"provider":"--bad","id":"x"}]}}"#))
    let choices = try JSONDecoder().decode([PiModel].self,from:packet(catalog.answer))
    precondition(choices.count == 2 && !catalog.answer.contains("discard") && catalog.done)
    for expected in [nil,choices[0],choices[1]] {
        var check = AgentProtocol(.pi,cwd:"/tmp",prompt:nil)
        check.selection = .inspect(expected)
        do {
            let outgoing = try check.receive(packet(handshakePi))
            precondition(!check.done && outgoing.count == 1 && outgoing[0].contains("get_available_models"))
            let provider = expected == nil ? "other" : "deepseek"
            let sent = try check.receive(packet(#"{"type":"response","id":"models","command":"get_available_models","success":true,"data":{"models":[{"provider":"\#(provider)","id":"fixture","headers":{"unused":"discard"}}]}}"#))
            let report = try JSONDecoder().decode(PiInspection.self,from:packet(check.answer))
            precondition(expected != choices[1] && report.model == choices[0] && sent.isEmpty && check.done)
            precondition(report.listed == (expected != nil) && !check.answer.contains("discard"))
        } catch is Failure {precondition(expected == choices[1])}
    }
    for handshake in [handshakePi,handshakePi.replacingOccurrences(of:"model",with:"absent")] {
        var diagnosis = AgentProtocol(.pi,cwd:"/tmp",prompt:nil)
        diagnosis.selection = .diagnostic
        let outbound = try diagnosis.receive(packet(handshake))
        precondition(outbound.count == 1 && outbound[0].contains("get_available_models"))
        let end = try diagnosis.receive(packet(#"{"type":"response","id":"models","command":"get_available_models","success":true,"data":{"models":[{"provider":"ollama-cloud","id":"deepseek-demo"},{"provider":"ollama-cloud","id":"deepseek-demo"},{"provider":"custom","id":"deepseek"},{"provider":"--unsupported","id":"a","headers":{"x":"discard"}}]}}"#))
        precondition(end.isEmpty && diagnosis.done && diagnosis.answer.contains("ollama-cloud · 1 件"))
        precondition(diagnosis.answer.contains("deepseek · 0 件") && !diagnosis.answer.contains("discard"))
        precondition(diagnosis.answer.contains("1 件は除外") && diagnosis.answer.contains(handshake == handshakePi ? "一覧にありません":"未確認"))
    }
    var forbidden = AgentProtocol(.pi,cwd:"/tmp",prompt:"never send")
    forbidden.selection = .diagnostic
    do {_ = try forbidden.receive(packet(handshakePi));fatalError("diagnostic prompt")} catch is Failure {}
    print("PASS Pi diagnosis / optional startup / provider IDs / deduplication / invalid IDs / no prompt")
    print("PASS Pi inspection / default / exact provider / mismatch / no prompt")
    var selected = AgentProtocol(.pi,cwd:"/tmp",prompt:"hello")
    selected.selection = .selected(choices[1])
    precondition(selected.selection.arguments == ["--provider","ollama-cloud","--model","demo:cloud"])
    do {
        _ = try selected.receive(packet(handshakePi))
        preconditionFailure("model mismatch")
    } catch is Failure {}
    selected.selection = .selected(choices[0])
    let verified = try selected.receive(packet(handshakePi))
    precondition(verified.first?.contains("hello") == true)
    print("PASS Pi model catalog / filtered fields / provider verification")
    var pi = AgentProtocol(.pi,cwd:"/tmp",prompt:"hello")
    let ask = try pi.receive(packet(#"{"type":"response","id":"takt","command":"get_state","success":true,"data":{}}"#))
    precondition(ask.count == 1 && !pi.log.accepted)
    _ = try pi.receive(packet(#"{"type":"response","id":"question","command":"prompt","success":true}"#))
    let revision = pi.log.revision
    _ = try pi.receive(packet(#"{"type":"agent_start"}"#))
    precondition(pi.log.accepted && pi.answer.isEmpty && pi.log.revision == revision)
    print("PASS Pi and Codex acknowledgement before answer / independent approval / heartbeat")
    _ = try pi.receive(packet(#"{"type":"message_update","assistantMessageEvent":{"type":"text_delta","delta":"世界"}}"#))
    _ = try pi.receive(packet(#"{"type":"agent_end"}"#))
    precondition(!pi.done && pi.answer == "世界")
    _ = try pi.receive(packet(#"{"type":"agent_settled","aborted":false}"#))
    precondition(pi.done)
    let piID = "01961234-0000-7000-8000-000000000000"
    let link = HarnessLink(host:"h",cwd:"/tmp",thread:piID,turn:"ab12")
    let args = try Harness.pi.piArguments(host:"h",cwd:"/tmp",previous:link)
    precondition(args.suffix(2) == ["--session",piID] && args.contains("--no-tools"))
    let ephemeral = try Harness.pi.piArguments(host:nil,cwd:"/tmp",previous:nil)
    precondition(ephemeral.contains("--no-session"))
    var restored = AgentProtocol(.pi,cwd:"/tmp",prompt:"next")
    restored.saveHost = "h"
    restored.previous = link
    let verify = try restored.receive(packet(#"{"type":"response","id":"takt","command":"get_state","success":true,"data":{"sessionId":"01961234-0000-7000-8000-000000000000","sessionFile":"fixture.jsonl","isStreaming":false,"pendingMessageCount":0}}"#))
    precondition(verify.count == 1 && verify[0].contains("ab12") && !verify[0].contains("next"))
    var stale = restored
    do {
        _ = try stale.receive(packet(#"{"type":"response","id":"check","command":"get_entries","success":true,"data":{"leafId":"changed","entries":[]}}"#))
        preconditionFailure("stale Pi")
    } catch is Failure {}
    let sent = try restored.receive(packet(#"{"type":"response","id":"check","command":"get_entries","success":true,"data":{"leafId":"ab12","entries":[]}}"#))
    precondition(sent.first?.contains("next") == true)
    let save = try restored.receive(packet(#"{"type":"agent_settled","aborted":false}"#))
    precondition(!restored.done && save.first?.contains("get_entries") == true)
    _ = try restored.receive(packet(#"{"type":"response","id":"save","command":"get_entries","success":true,"data":{"leafId":"cd34","entries":[]}}"#))
    precondition(restored.done)
    print("PASS Pi continuation / changed leaf refusal / ephemeral arguments")
    print("PASS Codex thread isolation / deltas / refusal / completion / Pi settled")
}

func checkArtifacts() throws {
    let base = "Skills/takt-artifact/"
    let skill = try String(contentsOfFile:base+"SKILL.md",encoding:.utf8)
    let sample = try String(contentsOfFile:base+"references/preview.json",encoding:.utf8)
    let invalid = try String(contentsOfFile:base+"references/invalid.json",encoding:.utf8)
    let linked = #"{"schemaVersion":1,"type":"artifact","id":"flow","title":"曲送り","format":"diagram","content":{"nodes":[{"id":"a","label":"次の曲を確認","file":"Sources/Player.swift","line":2,"endLine":3}],"edges":[]},"actions":[{"kind":"openFile","target":"a","label":"実装を読む"},{"kind":"highlight","target":"a","label":"境界条件を見る"},{"kind":"presentDiff","target":"a","label":"変更を確認"}]}"#
    let diagram = Artifact.decode(linked)!
    let destinations = diagram.actions!.compactMap{diagram.destination($0)}
    precondition(destinations.count == 3 && destinations[0].lines == nil && !destinations[0].diff)
    precondition(destinations[1].lines == 2...3 && destinations[2].diff && destinations[2].lines == nil)
    let source = "先頭\r\n🎵\r\n次の曲\r\n終了"
    let range = try destinations[1].selection(in:source)!
    precondition(source[range] == "🎵\r\n次の曲")
    do {_ = try destinations[1].selection(in:"古い版");fatalError("missing lines")} catch is Failure {}
    for (a,b) in [("Sources/Player.swift",".env"),("Sources/Player.swift","../file"),("highlight","openFile"),("presentDiff","run"),(#""target":"a""#,#""target":"missing""#),(#""endLine":3"#,#""endLine":1"#),(#""line":2,"#,"")] {
        precondition(Artifact.decode(linked.replacingOccurrences(of:a,with:b)) == nil)
    }
    let trackedJSON = linked.replacingOccurrences(of:#""endLine":3"#,with:#""endLine":3,"excerpt":"🎵\n次の曲""#)
    let tracked = Artifact.decode(trackedJSON)!
    let evaluation = try tracked.withoutSourceExcerpts().visualJSON()
    precondition(!evaluation.contains("excerpt") && !evaluation.contains("🎵"))
    precondition(Artifact.decode(evaluation)?.content.nodes[0].endLine == 3)
    let link = tracked.destination(tracked.actions![1])!
    precondition(link == tracked.content.nodes[0].sourceLink && link.excerpt != nil)
    let shifted = "追加\n追加\n"+source
    let located = try link.selection(in:shifted)!
    precondition(shifted[located] == "🎵\r\n次の曲" && shifted[..<located.lowerBound] == "追加\n追加\n先頭\r\n")
    let earlier = "🎵\n次の曲"
    let prior = try link.selection(in:earlier)!
    precondition(earlier[prior] == earlier)
    for changed in [source+source,"先頭\n🎵\n別の曲","先頭\n 🎵\n次の曲"] {
        do {_ = try link.selection(in:changed);fatalError("ambiguous or stale selection")} catch is Failure {}
    }
    for bad in ["1","1\\n2\\n3",String(repeating:"🎵",count:513)+"\\n2"] {
        precondition(Artifact.decode(trackedJSON.replacingOccurrences(of:#"🎵\n次の曲"#,with:bad)) == nil)
    }
    print("PASS diagram source relocation / CRLF / moved up and down / duplicate / edited / limits")
    print("PASS diagram actions / file / range / diff / CRLF / missing line / invalid target")
    let reply = VisualReply(skill)
    precondition(reply.items.count == 1 && reply.items[0].page == 2)
    precondition(Artifact.decode(sample)?.page == 3 && Artifact.decode(invalid) == nil)
    let block = "```takt-artifact\n"+sample+"```"
    let mixed = VisualReply("最初\n"+block+"\n最後")
    precondition(mixed.items.count == 1 && mixed.text == "最初\n最後")
    let excerpt = MessageExcerpt(Message(id:"reply-1",body:"最初\n"+block+"\n最後",origin:"fork",role:"Pi"))
    precondition(excerpt.text == mixed.text)
    precondition(excerpt.quote(excerpt.text.range(of:"最後"))?.text == "会話 [Pi · 4–5 文字目 · reply-1]\n最後")
    let preview = mixed.items[0]
    let version = ReaderState.Visual(message:"answer",artifact:preview.id)
    let answer = Message(id:"answer",body:block,origin:"main",role:"Codex")
    let stale = Message(id:"other",body:block,origin:"main",role:"Codex")
    precondition(version.resolve([answer])?.title == preview.title && version.resolve([stale]) == nil)
    let canvas = CGSize(width:120,height:120)
    let frames = ["0":CGRect(x:10,y:10,width:80,height:20),"1":CGRect(x:10,y:40,width:90,height:20),"2":CGRect(x:10,y:70,width:100,height:30)]
    let area = PreviewRegion(CGPoint(x:150,y:90),CGPoint(x:20,y:30),size:canvas)!
    precondition(area.rect == CGRect(x:20,y:30,width:100,height:60))
    precondition(area.nodes(preview,frames:frames).map(\.id) == ["1","2"])
    let regionText = area.quote(preview,message:"reply-1",frames:frames,radius:14)!.text
    precondition(regionText.contains("reply-1 · review") && regionText.contains("差分を見る") && !regionText.contains("[0 ·"))
    precondition(area.quote(preview,message:"reply-1",frames:[:],radius:14) == nil)
    let gap = PreviewRegion(CGPoint(x:10,y:31),CGPoint(x:100,y:39),size:canvas)!
    precondition(gap.quote(preview,message:"x",frames:frames,radius:0)!.text.contains("余白"))
    precondition(PreviewRegion(.zero,CGPoint(x:1,y:30),size:canvas) == nil)
    let regionQuote = area.quote(preview,message:"reply-1",frames:frames,radius:18,tint:.mint)!
    let pointer = PreviewPointer(version:.init(message:"reply-1",artifact:preview.id),quote:regionQuote)
    precondition(pointer.resolve(("reply-1",preview)) == regionQuote && pointer.resolve(("reply-2",preview)) == nil)
    precondition(pointer.resolve(("reply-1",diagram)) == nil && regionQuote.text.contains("#1BAD92"))
    var history = RecentReferences()
    let place = ReferenceScope(session:"session",branch:"fork",host:"host",root:"/project")
    history.remember(regionQuote,in:place)
    var pinned = ContextTray()
    pinned.add("another",pinned:true)
    let start = history.capture(in:place,selection:regionQuote,tray:pinned,preview:true)
    let cleared = history.capture(in:place,selection:nil,tray:pinned,preview:true)
    for utterance in ["この範囲を直して","この余白を広げて","囲んだ範囲を説明して","ここを変更して"] {
        precondition(start.candidates(utterance) == [regionQuote] && cleared.candidates(utterance) == [])
    }
    precondition(cleared.candidates("さっきの範囲を説明して") == [regionQuote])
    precondition(start.candidates("この図解を説明して") == [])
    print("PASS preview voice / recording snapshot / stale version / clear / pinned fallback / recent")
    print("PASS preview region / reverse drag / clipping / touching edges / whitespace / missing layout")
    let element = preview.quoteNode(preview.content.nodes[0].id,message:excerpt.id)
    precondition(element?.text.contains("reply-1 · review · 要素") == true)
    precondition(preview.quoteNode("absent",message:excerpt.id) == nil)
    let long = MessageExcerpt(Message(id:"1",body:String(repeating:"🌙",count:4001),origin:"main",role:"user"))
    precondition(long.quote(nil)?.text.hasSuffix("…（抜粋）") == true)
    precondition(long.quote(long.text.startIndex..<long.text.startIndex) == nil)
    print("PASS conversation selection / artifact separation / node version / Unicode limit")
    for broken in [block+"\n"+block,String(block.dropLast()),block.replacingOccurrences(of:"\"schemaVersion\": 1",with:"\"schemaVersion\": 99"),
                   block.replacingOccurrences(of:"\"type\":",with:"\"actions\":[{\"kind\":\"run\",\"target\":\"review\",\"label\":\"test\"}],\"type\":")] {
        let raw = VisualReply(broken)
        precondition(raw.items.isEmpty && raw.text == broken)
    }
    for path in ["../outside","/absolute","a/../b","file:///tmp/report"] {
        let bad = skill.replacingOccurrences(of:"\"label\":\"入力\"",with:"\"label\":\"入力\",\"file\":\""+path+"\"")
        precondition(VisualReply(bad).items.isEmpty)
    }
    print("PASS Skill samples / incomplete and duplicate blocks / paths / actions")
}

func checkVoiceTarget() throws {
    var pinnedTray = ContextTray()
    pinnedTray.add("selected")
    pinnedTray.add("selected",pinned:true)
    pinnedTray.add("selected")
    pinnedTray.consume()
    precondition(pinnedTray.items.count == 1 && pinnedTray.items[0].pinned)
    precondition(OperationRequest.parse("競合の差分を開いて。",spoken:true).intent == .conflictDiff)
    precondition(OperationRequest.parse("競合の Ｄｉｆｆ を開いて",spoken:true).intent == .conflictDiff)
    precondition(TaktIntent.local("競合を解決して") == .unknown)
    for (requested,active,empty,busy,expected) in [(true,true,true,false,true),(false,true,true,false,false),
        (true,false,true,false,false),(true,true,false,false,false),(true,true,true,true,false)] {
        var launch = CommandRecordingLaunch()
        precondition(launch.take(requested:requested,active:active,empty:empty,busy:busy) == expected)
        precondition(!launch.take(requested:true,active:true,empty:true,busy:false))
    }
    print("PASS command recording / explicit launch only / inactive / draft / busy / no relaunch")
    precondition(TaktIntent.local("ここを固定して") == .pinSelection)
    precondition(TaktIntent.local("Codex に切り替えて") == .toCodex)
    precondition(TaktIntent.local("Pi に切り替えて") == .toPi)
    precondition(TaktIntent.local("宛先をメモに") == .toMemo)
    print("PASS selection pin promotion / repeated pin / recipient commands")
    var files = FileReferences()
    precondition(files.item == nil)
    for path in ["/tmp/test","../file","secrets.json","a/.env","id_rsa","bad\nname"] {
        do {try files.toggle(path);fatalError("protected reference")} catch is Failure {}
    }
    try files.toggle("Sources/A.swift")
    try files.toggle("Tests/日本語 file.swift")
    precondition(files.item?.text == "ファイル [相対パスのみ · 2件]\n• Sources/A.swift\n• Tests/日本語 file.swift")
    let capturedFiles = RecentReferences().capture(in:.init(session:"s",branch:"b",host:"host",root:"/fixture"),
                                                   selection:files.item,tray:ContextTray(),files:files)
    for (speech,expected) in [("選んだファイルの差分を説明して",FileQuoteMode.diff),("選択したファイルの Diff を比較",.diff),
                              ("これらのファイルの中身を比較して",.code),("このファイルの全文",.code),
                              ("このファイルの差分とコード",.paths),("選択中のファイルの内容は含めない",.paths)] {
        let result = try capturedFiles.fileRequest(speech,current:files)
        precondition(result == expected)
    }
    let ordinary = try capturedFiles.fileRequest("さっきのファイルの差分",current:files)
    precondition(ordinary == nil)
    try files.toggle("Sources/A.swift")
    do {
        _ = try capturedFiles.fileRequest("このファイルの中身",current:files)
        fatalError("changed selection")
    } catch is Failure {}
    print("PASS spoken file quotes / code / Diff / ambiguity / changed selection")
    precondition(files.paths == ["Tests/日本語 file.swift"])
    for n in 1...49 {try files.toggle("file-\(n)")}
    do {try files.toggle("overflow");fatalError("limit")} catch is Failure {}
    precondition(files.paths.count == 50)
    print("PASS multiple path references / protected paths / order / removal / limit")
    var commandHold = CommandHold.idle
    precondition(CommandHold.delay == .milliseconds(200))
    precondition(!commandHold.press(key:55,alone:true) && !commandHold.press(key:54,alone:false))
    precondition(commandHold.press(key:54,alone:true) && !commandHold.reset())
    precondition(!commandHold.elapsed(ready:true))
    precondition(commandHold.press(key:54,alone:true) && !commandHold.elapsed(ready:false))
    precondition(commandHold.press(key:54,alone:true) && commandHold.elapsed(ready:true))
    precondition(commandHold.reset() && !commandHold.reset())
    var oldShortcut = HoldKey()
    precondition(oldShortcut.event(key:49,down:true,repeated:false,configured:0,ready:true,plain:false) == .pass)
    print("PASS right Command / short press / chord / interruption / release / Option Space pass-through")
    var hold = HoldKey()
    func key(_ code:UInt16 = 105,_ down:Bool = true,_ repeatKey:Bool = false,_ ready:Bool = true,_ choice:Int = 13)->HoldKey.Action {
        hold.event(key:code,down:down,repeated:repeatKey,configured:choice,ready:ready)
    }
    precondition(key(105,true,false,true,0) == .pass && key(105,true,false,false) == .pass)
    precondition(key() == .start && key(105,true,true) == .consume && key(107,false) == .pass)
    precondition(key(105,false,false,false) == .finish && key(105,false) == .pass)
    precondition(key() == .start && hold.interrupt() == .cancel && hold.interrupt() == .pass)
    precondition(key(105,true,true) == .pass && key(105,false) == .pass)
    print("PASS hold key / release while busy / repeat suppression / lost focus")
    for (number,code) in HoldKey.keys {
        var latch = HoldKey()
        func press(_ down:Bool,_ ready:Bool = false,_ repeatKey:Bool = false,_ plain:Bool = true)->HoldKey.Action {
            latch.event(key:code,down:down,repeated:repeatKey,configured:number,ready:ready,toggle:true,plain:plain)
        }
        precondition(press(true) == .pass && press(true,true,false,false) == .pass)
        precondition(press(true,true) == .start && press(false) == .consume)
        precondition(press(true,false,true) == .consume && press(true,false,false,false) == .consume)
        precondition(press(true) == .finish && press(false) == .pass)
        precondition(press(true,true) == .start && latch.interrupt() == .cancel && press(false) == .pass)
        precondition(press(true,true) == .start && press(true) == .finish)
    }
    print("PASS TourBox toggle / F13-F19 / taps and down-only / modifiers / repeats / interruption")
    let fields = ["session","branch","head","Codex","file","引用","前の下書き"]
    let location = ReferenceScope(session:"session",branch:"branch",host:"host",root:"/project",rexSession:"terminal",block:"block")
    func target(_ f:[String],at workspace:ReferenceScope? = nil,pin:Bool = false) -> VoiceTarget {
        var tray = ContextTray()
        tray.add(f[5],pinned:pin)
        return VoiceTarget(session:f[0],branch:f[1],head:f[2],agent:f[3],file:f[4],quote:f[5],draft:f[6],scope:workspace ?? location,tray:tray)
    }
    let pinned = target(fields)
    let previews = try ["","追加","追加です"].map {try pinned.appending($0,to:pinned)}
    precondition(previews == ["前の下書き","前の下書き\n追加","前の下書き\n追加です"])
    print("PASS retained draft and replacement of provisional suffix")
    var changedSession = location,changedBlock = location
    changedSession.rexSession = "replacement"
    changedBlock.block = "replacement"
    let changedRoot = ReferenceScope(session:"session",branch:"branch",host:"host",root:"/other",rexSession:"terminal",block:"block")
    let changedHost = ReferenceScope(session:"session",branch:"branch",host:"other",root:"/project",rexSession:"terminal",block:"block")
    for change in [target(fields,at:changedSession),target(fields,at:changedBlock),target(fields,at:changedRoot),
                   target(fields,at:changedHost),target(fields,pin:true)] {
        do {_ = try pinned.appending("途中の文字",to:change);fatalError("cross-target dictation")} catch is Failure {}
    }
    let composed = ReferenceScope(session:"s",branch:"b",host:"h",root:"/tmp/é")
    let decomposed = ReferenceScope(session:"s",branch:"b",host:"h",root:"/tmp/e\u{301}")
    precondition(composed != decomposed)
    for index in 4...6 {
        var first = fields,second = fields
        first[index] = "é"
        second[index] = "e\u{301}"
        do {_ = try target(first).appending("質問",to:target(second));fatalError("different UTF-8 target")} catch is Failure {}
    }
    print("PASS voice partial recovery / changed Rex session, block, root, host or pin refused")
    let result = try pinned.appending("  説明して  ",to:pinned)
    precondition(result == "前の下書き\n説明して")
    let silence = try pinned.appending(" ",to:pinned)
    precondition(silence == pinned.draft)
    for i in fields.indices {
        var changed = fields
        changed[i] += "X"
        do {
            _ = try pinned.appending("質問",to:target(changed))
            fatalError("target mismatch")
        } catch is Failure {}
    }
    let file = "前\r\n日本語\r\n🌙\r\n後"
    let range = file.range(of:"日本語\r\n🌙\r\n")!
    precondition(CodeQuote.make(path:"A",text:file,range:range,diff:true) == "A [Diff 表示 2–3 行目]\n日本語\r\n🌙\r\n")
    let scope = ReferenceScope(session:"s",branch:"main",host:"a",root:"/project")
    let other = ReferenceScope(session:"s",branch:"fork",host:"a",root:"/project")
    var recent = RecentReferences()
    let first = ContextTray.Item(text:"1",pinned:false)
    let second = ContextTray.Item(text:"2",pinned:false,source:QuoteSource(path:"A",diff:true,content:"2"))
    recent.remember(first,in:scope)
    let atStart = recent.capture(in:scope,selection:second,tray:ContextTray())
    recent.remember(second,in:scope)
    recent.remember(second,in:scope)
    precondition(atStart.candidates("ここだけ修正") == [second])
    var oldTray = ContextTray()
    oldTray.add("old",pinned:true,source:second.source)
    let missing = recent.capture(in:scope,selection:nil,tray:oldTray,terminal:first)
    precondition(missing.candidates("ここだけ 修正して。") == [])
    let mixed = recent.capture(in:scope,selection:second,tray:oldTray,terminal:first)
    precondition(mixed.candidates("この選択範囲だけ修正して") == [second])
    precondition(mixed.candidates("このログを説明して") == [first])
    print("PASS spoken edit / no pinned fallback / selection wins over terminal")
    precondition(atStart.candidates("さっきの変更") == [first])
    precondition(atStart.candidates("続けて") == nil)
    let after = recent.capture(in:scope,selection:nil,tray:ContextTray())
    precondition(after.candidates("先ほどの箇所") == [second,first])
    precondition(after.candidates("ここを説明して") == [])
    precondition(recent.capture(in:other,selection:nil,tray:ContextTray()).candidates("さっき") == [])
    for i in 1...8 {recent.remember(.init(text:String(i),pinned:false),in:scope)}
    precondition(recent.capture(in:scope,selection:nil,tray:ContextTray()).recent.count == 5)
    print("PASS spoken references / capture time / ambiguous options / branch isolation / bounded history")
    print("PASS voice target / draft preservation / empty speech / CRLF quote")
}

func checkExecutionLog() throws {
    var log = ExecutionLog()
    var parallel = ExecutionLog()
    parallel.codex("item/started",["item":["type":"commandExecution","id":"long","status":"inProgress"]])
    for i in 0..<25 {
        parallel.codex("item/completed",["item":["type":"commandExecution","id":"short-\(i)","status":"completed","exitCode":0]])
    }
    for invalid:Any in [NSNull(),false,"0",0.5] {
        parallel.codex("item/completed",["item":["type":"commandExecution","id":UUID().uuidString,"status":"completed","exitCode":invalid]])
        precondition(parallel.entries.last?.status == .unknown && parallel.entries.last?.exit == nil)
    }
    parallel.codex("item/completed",["item":["type":"commandExecution","id":"missing","status":"completed"]])
    parallel.codex("item/completed",["item":["type":"commandExecution","id":"failure","status":"completed","exitCode":2]])
    precondition(parallel.latest?.id == "long" && parallel.runningCount == 1 && parallel.problems.count == 6)
    let failedID = try parallel.jobSelection(.failedJob,pinned:nil)
    let previousID = try parallel.jobSelection(.priorJob,pinned:failedID)
    let nextID = try parallel.jobSelection(.nextJob,pinned:previousID)
    precondition(failedID == "failure" && previousID == "missing" && nextID == failedID)
    precondition((try? parallel.jobSelection(.nextJob,pinned:failedID)) == nil)
    precondition((try? parallel.jobSelection(.priorJob,pinned:"evicted")) == nil)
    precondition(parallel.problems.first?.exit == 2 && parallel.problems[1].summary.contains("終了コード未取得"))
    parallel.codex("item/completed",["item":["type":"commandExecution","id":"long","status":"completed","exitCode":0]])
    precondition(parallel.runningCount == 0 && parallel.entries.count == 20 && parallel.receipts.first?.status == .success)
    print("PASS terminal / no implicit zero / parallel failures / preserve running job at history limit")
    var usageLog = ExecutionLog()
    for value:Any in [42,43,true,-1,1.5,"45"] {
        usageLog.pi(["type":"message_end","message":["role":"assistant","usage":["totalTokens":value]]])
    }
    precondition(usageLog.usage == .init(source:.pi,total:43))
    print("PASS Pi latest reported token count / invalid values ignored")
    func start(_ id:String) {
        log.codex("item/started",["item":["type":"commandExecution","id":id,"command":"swift test","status":"inProgress"]])
    }
    start("first")
    log.codex("item/commandExecution/outputDelta",["itemId":"first","delta":"途中"])
    start("second")
    log.codex("item/completed",["item":["type":"commandExecution","id":"first","status":"completed","aggregatedOutput":"完了","exitCode":0,"durationMs":25]])
    log.codex("item/commandExecution/outputDelta",["itemId":"first","delta":"late"])
    precondition(log.entries.first?.output == "完了" && log.entries.first?.status == .success)
    precondition(log.latest?.id == "second" && log.latest?.status == .running)
    var pending = log.latest!
    pending.write("unfinished")
    precondition(pending.excerpt(runID:"run",range:pending.output.startIndex..<pending.output.endIndex) == nil)
    var event = log.entries.first!
    event.write("private\nエラー🌙\n詳細\nprivate")
    let excerpt = event.excerpt(runID:"run",range:event.output.range(of:"エラー🌙\n詳細\n")!)!
    precondition(excerpt.contains("表示 2–3 行目") && excerpt.contains("実行 run · 項目 first") && !excerpt.contains("private"))
    precondition(!excerpt.contains("swift test"))
    let code = ContextTray.Item(text:"code",pinned:false)
    let terminal = ContextTray.Item(text:excerpt,pinned:false)
    let refs = RecentReferences().capture(in:.init(session:"s",branch:"b",host:"h",root:"/w"),selection:code,tray:ContextTray(),terminal:terminal)
    precondition(refs.candidates("ここを説明して") == [code,terminal])
    precondition(refs.candidates("このエラーを調べて") == [terminal])
    print("PASS terminal range / run binding / speech ambiguity / unselected output excluded")
    log.disconnect()
    precondition(log.latest?.status == .unknown && log.entries.first?.duration == 25)
    start("third")
    log.codex("item/completed",["item":["type":"commandExecution","id":"third","status":"completed","exitCode":1]])
    precondition(log.latest?.status == .failed)
    log.pi(["type":"tool_execution_start","toolName":"bash","toolCallId":"pi","args":["command":"echo テスト"]])
    log.pi(["type":"tool_execution_end","toolName":"bash","toolCallId":"pi","isError":false,"result":["content":[["type":"text","text":"テスト"]]]])
    precondition(log.latest?.output == "テスト" && log.latest?.status == .success)
    for i in 1...30 {start("command-\(i)")}
    log.codex("item/commandExecution/outputDelta",["itemId":"command-30","delta":String(repeating:"文",count:40000)])
    precondition(log.entries.count == 20 && log.latest!.output.utf8.count < 33000)
    print("PASS command streams / concurrent commands / disconnect / exit states / bounds")
}
