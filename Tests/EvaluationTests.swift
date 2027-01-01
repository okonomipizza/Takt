import Foundation

func checkEvaluation(_ dir:URL) throws {
    let model = "test"
    let data = try Evaluation.payload(model:model,state:"許可した内容")
    let repeated = try Evaluation.payload(model:model,state:"許可した内容")
    precondition(repeated == data)
    let request = try JSONSerialization.jsonObject(with:data) as! [String:Any]
    precondition(request["state"] as? String == "許可した内容" && (request["questions"] as! [String:Any]).count == 4)
    var answers:[String:Any] = [:]
    for (key,_,_) in Evaluation.checks {
        answers[key] = ["confidence":key=="coverage" ? 0.45 : 0.99,"choice":key=="clarity" ? "revise":"pass","type":"choice"] as [String:Any]
    }
    let old = try Evaluation.stored(JSONSerialization.data(withJSONObject:["answers":answers]))
    precondition(old.receipt == nil)
    let score = try Evaluation.parse(JSONSerialization.data(withJSONObject:["answers":answers,"model":"resolved-v1",
        "usage":["input_tokens":145,"output_tokens":7],"receipt":["model":"ignore"]]))
    precondition(score.receipt?.model == "resolved-v1")
    precondition(score.answers["coverage"]?.choice == .unknown && score.revisions == ["ラベルの明瞭さ"])
    answers["coverage"] = nil
    do {
        _ = try Evaluation.parse(JSONSerialization.data(withJSONObject:["answers":answers]))
        fatalError("missing criterion")
    } catch is Failure {}
    let db = Notebook(url:dir.appendingPathComponent("visual.sqlite"))
    let json = try String(contentsOfFile:"Skills/takt-artifact/references/preview.json",encoding:.utf8)
    let answer = "説明\n```takt-artifact\n"+json+"```"
    var h = try db.history("a")
    func create(_ question:String)throws -> VisualVersion {
        h = try db.history("a",.append(h.current!,question,"user"))
        h = try db.history("a",.append(h.current!,answer,"Pi"))
        return VisualVersion(url:db.url,message:h.current!.head,artifact:"review")
    }
    let one = try create("一つ目")
    try one.update(comment:"初稿",radius:18,score:score,model:model)
    try one.update(comment:"直して",radius:20)
    try Connection(db.url).run("ALTER TABLE visual_versions DROP COLUMN tint")
    let two = try create("二つ目")
    let ref = PreviewReference(message:one.message,artifact:one.artifact,radius:19,tint:.rose)
    var tray = ContextTray()
    tray.add("選んだ範囲",pinned:true,preview:ref)
    let pending = ComposerDraft(text:"この範囲を直して",tray:tray)
    _ = try db.history("a",.saveDraft(h.current!,nil,pending))
    let restoredPreview = try Notebook(url:db.url).history("a")
    precondition(restoredPreview.saved == pending)
    let full = restoredPreview.saved!.tray.items[0].preview!.resolve(in:restoredPreview.messages)!
    precondition(full.agent == .pi && Artifact.decode(full.json)?.previewTint == .rose && Artifact.decode(full.json)?.previewRadius == 19)
    precondition(ref.resolve(in:h.messages.filter{$0.id != one.message}) == nil)
    _ = try db.history("a",.saveDraft(h.current!,pending,nil))
    print("PASS preview reference / scoped restore / original appearance / reused id / absent source")
    let index = VisualHistory(messages:h.messages+[Message(id:"ignored",body:answer,origin:"a",role:"user")],page:3)
    let key = VisualHistory.Entry.Key(message:one.message,artifact:one.artifact)
    precondition(index.entries.count == 2 && index.index(key) == 0 && index.neighbor(key,offset:-1) == nil)
    precondition(index.neighbor(key,offset:1)?.id.message == two.message)
    precondition(VisualHistory(messages:h.messages,page:2).entries.isEmpty)
    precondition(TaktIntent.local("前の版に戻って") == .previousVisual && TaktIntent.local("最新版に戻って") == .latestVisual)
    print("PASS visual history / repeated IDs / page filter / author / voice navigation")
    let first = try one.read(),second = try two.read()
    precondition(first.model == model && first.score?.receipt?.model == "resolved-v1")
    precondition(first.score?.receipt?.usage.input_tokens == 145 && first.score?.receipt?.usage.output_tokens == 7)
    print("PASS Jev evaluation / requested and resolved model / saved usage / legacy score")
    precondition(first.prompt == "一つ目" && first.explanation == "説明" && first.comment == "直して" && first.radius == 20)
    precondition(first.score?.revisions.count == 1 && second.prompt == "二つ目" && second.score == nil && second.comment.isEmpty)
    let spoken = BranchSpeech.visualComment.draft("余白を広げて",finalized:true,appendTo:first.comment)!
    let draft = VisualVersion.Draft(comment:spoken,radius:24)
    let changed = try one.autosave(draft,after:first)
    let current = try one.read()
    let unchanged = try one.autosave(draft,after:current)
    precondition(changed && !unchanged && current.comment == "直して\n余白を広げて" && current.radius == 24)
    precondition(current.score != nil && current.model == first.model)
    do {
        try one.autosave(.init(comment:"stale",radius:14),after:first)
        fatalError("overwrote a newer visual comment")
    } catch is Failure {}
    precondition(current.tint == .app)
    let colored = VisualVersion.Draft(comment:current.comment,radius:current.radius,tint:.mint)
    try one.autosave(colored,after:current)
    let restored = try one.read()
    precondition(restored.tint == .mint && restored.score != nil)
    do {
        try one.autosave(.init(comment:current.comment,radius:current.radius,tint:.rose),after:current)
        fatalError("stale tint")
    } catch is Failure {}
    let styled = try colored.applying(to:Artifact.decode(json)!).visualJSON()
    precondition(Artifact.decode(styled)?.previewTint == .mint && Artifact.decode(styled)?.previewRadius == 24)
    precondition(Artifact.decode(styled.replacingOccurrences(of:"#1BAD92",with:"#123456")) == nil)
    print("PASS preview palette / legacy migration / color conflict / revision round trip")
    let artifact = Artifact.decode(json)!
    let previous = VisualVersion.Draft(comment:"新しいコメント",radius:18)
    let oldInstruction = try previous.revision(for:artifact,after:restored)
    let modified = try colored.revision(for:artifact,after:restored)
    precondition(oldInstruction.contains("要修正の観点　ラベルの明瞭さ") && !modified.contains("要修正の観点"))
    precondition(modified.contains("#1BAD92") && restored.applicable(to:draft) == nil)
    let late = VisualVersion.Draft(comment:"送信時",radius:24,tint:.rose)
    try one.update(comment:colored.comment,radius:colored.radius,tint:colored.tint,score:score,evaluated:late.appearance,model:model,expected:restored)
    let received = try one.read()
    precondition(received.tint == .mint && received.applicable(to:colored) == nil && received.applicable(to:late) != nil)
    let parsed = try Evaluation.parse(JSONEncoder().encode(received.score!))
    precondition(parsed.evaluatedAppearance == nil)
    let legacy = try Evaluation.stored(JSONEncoder().encode(score))
    precondition(legacy.evaluatedAppearance == nil)
    print("PASS Jev revision / appearance match / comment only / late result / legacy / ignore external metadata")
    let other = try two.read()
    precondition(other.comment.isEmpty && other.radius == 14 && other.tint == .app)
    precondition(BranchSpeech.visualComment.draft("追加",finalized:true,appendTo:String(repeating:"a",count:16000)) == nil)
    print("PASS visual draft / voice append / score preservation / conflict / version isolation")
    let path = "/example"
    let session = try db.library(.add(path)).current!
    let start = try db.history(path,session:session)
    let task = RunLedger(url:db.url,id:UUID().uuidString)
    let live = try db.history(path,.begin(start.current!,task.id,"原案",.codex,"fixture",false),session:session)
    let link = HarnessLink(host:"host",cwd:path,thread:"test",turn:"turn")
    try task.bind(link)
    for text in ["配色を修正","余白を調整"] {
        try task.enqueue(text,agent:.codex)
        try task.transition(task.instruction!,to:.dispatching)
        try task.transition(task.instruction!,to:.accepted)
        task.release(task.instruction!)
    }
    try task.enqueue("not-in-export",agent:.codex)
    let cut = try db.history(path,.finish(live.current!,task.id,"接続中断",.unknown),session:session)
    let done = try db.history(path,.recover(cut.current!,task.id,"fixture",link,answer),session:session)
    precondition(done.messages.map(\.role) == ["user","instruction","instruction","status","Codex"])
    let bytes = try SessionFile.export(session,from:db.url)
    precondition(!String(decoding:bytes,as:UTF8.self).contains("not-in-export"))
    let encoded = String(decoding:bytes,as:UTF8.self)
    precondition(encoded.contains(#""version":"2""#))
    let downgrade = encoded.replacingOccurrences(of:#""version":"2""#,with:#""version":"1""#)
    do {_ = try SessionFile(Data(downgrade.utf8));fatalError("instruction in v1")} catch is Failure {}
    let copy = try db.library(.importCopy(session,SessionFile(bytes))).current!
    let imported = try db.history(path,session:copy)
    precondition(imported.messages.map(\.body) == done.messages.map(\.body))
    for conversation in [done,imported] {
        let recovered = try VisualVersion(url:db.url,message:conversation.current!.head,artifact:"review").read()
        precondition(recovered.prompt == "原案\n\n追加指示 · 配色を修正\n\n追加指示 · 余白を調整")
    }
    print("PASS ordered accepted instructions / recovery without duplication / JSONL / visual context")
    print("PASS Jev visual criteria / uncertainty / incomplete response / immutable version keys")
}

private final class JevTransportFixture:URLProtocol,@unchecked Sendable {
    override class func canInit(with request:URLRequest)->Bool {true}
    override class func canonicalRequest(for request:URLRequest)->URLRequest {request}
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        let auth = request.value(forHTTPHeaderField:"Authorization")
        precondition(auth == "Bearer fixture" || auth == "Bearer trial-fixture")
        precondition(request.value(forHTTPHeaderField:"Cookie") == nil)
        var status = 200
        var response = Data()
        if request.httpMethod == "GET" {
            precondition(url.absoluteString == "https://api.typesafe.ai/v1/models")
            precondition(request.httpBody == nil && request.httpBodyStream == nil)
            response = Data((auth == "Bearer trial-fixture" ? #"{"models":[{"name":"trial"}]}"# : #"{"models":[{"name":"demo"}]}"#).utf8)
        } else {
            precondition(request.httpMethod == "POST" && url.absoluteString == "https://api.typesafe.ai/v1/systemone")
            precondition(request.value(forHTTPHeaderField:"Content-Type") == "application/json")
            var data = request.httpBody ?? Data()
            if let stream = request.httpBodyStream {
                stream.open()
                defer {stream.close()}
                var buffer = [UInt8](repeating:0,count:4096)
                while true {
                    let count = stream.read(&buffer,maxLength:4096)
                    precondition(count >= 0)
                    if count == 0 {break}
                    data.append(contentsOf:buffer.prefix(count))
                }
            }
            precondition(!String(decoding:data,as:UTF8.self).contains("trial-fixture"))
            let payload = try! JSONSerialization.jsonObject(with:data) as! [String:Any]
            precondition(Set(payload.keys) == ["model","state","questions"] && payload["model"] as? String == "demo")
            let questions = payload["questions"] as! [String:Any]
            switch payload["state"] as? String {
            case "保存前のテスト":
                precondition(auth == "Bearer trial-fixture")
                response = Data(#"{"answers":{"intent":{"choice":"diff","confidence":0.95,"type":"choice"}}}"#.utf8)
            case "差分を見たい":
                precondition(Array(questions.keys) == ["intent"])
                response = Data(#"{"answers":{"intent":{"choice":"diff","confidence":0.95,"type":"choice"}}}"#.utf8)
            case "評価対象":
                precondition(Set(questions.keys) == Set(Evaluation.checks.map{$0.0}))
                let answers = questions.mapValues {_ in ["choice":"pass","confidence":0.96,"type":"choice"] as [String:Any]}
                response = try! JSONSerialization.data(withJSONObject:["answers":answers])
            case "制限": status = 429
            default: preconditionFailure("unexpected state")
            }
        }
        let http = HTTPURLResponse(url:url,statusCode:status,httpVersion:nil,headerFields:["Content-Type":"application/json"])!
        client?.urlProtocol(self,didReceive:http,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:response)
        client?.urlProtocolDidFinishLoading(self)
    }
}

func checkJevTransport() async throws {
    let client = JevClient(fixture:JevTransportFixture.self)
    var saved = "original"
    var trial = JevTrial(key:" trial-fixture ")
    precondition(trial.selected(saved) == "original")
    trial.model = "candidate"
    precondition(trial.selected(saved) == "candidate" && saved == "original")
    do {
        saved = try trial.save(current:saved,replacing:true) {_,_ in throw Failure("fixture failure")}
        fatalError("unexpected save")
    } catch is Failure {}
    precondition(saved == "original" && trial.selected(saved) == "candidate")
    trial = JevTrial()
    precondition(trial.selected(saved) == "original")
    trial = JevTrial(key:" trial-fixture ",model:" ")
    do {
        saved = try trial.save(current:saved,replacing:true) {_,_ in fatalError("blank model write")}
        fatalError("blank model")
    } catch is Failure {}
    trial.model = "candidate"
    saved = try trial.save(current:saved,replacing:true) {key,replace in
        precondition(key == "trial-fixture" && replace)
    }
    precondition(saved == "candidate")
    print("PASS Jev trial model / discard / failed storage / empty model / successful replacement")
    let trialModels = try await client.models(trialKey:" trial-fixture ")
    precondition(trialModels == ["trial"])
    for invalid in ["", " ", "a b", "a\rb", "a\u{0}b"] {
        do {_ = try await client.models(trialKey:invalid);fatalError("invalid key fallback")} catch is Failure {}
    }
    let result = try await JevSample(text:"保存前のテスト",expected:.diff).check(model:"demo") {data in
        try await JevClient(fixture:JevTransportFixture.self).request(body:data,trialKey:"trial-fixture")
    }
    precondition(result.contains("想定と一致"))
    print("PASS Jev unsaved key / models / Japanese sample / no fallback / no key in payload")
    let models = try await client.models()
    precondition(models == ["demo"])
    let decision = try await client.classify(model:models[0],text:"差分を見たい")
    precondition(decision.intent == .diff)
    let body = try Evaluation.payload(model:models[0],state:"評価対象")
    let evaluation = try Evaluation.parse(await client.request(body:body))
    precondition(evaluation.answers.count == 4 && evaluation.revisions.isEmpty)
    do {
        _ = try await client.classify(model:models[0],text:"制限")
        preconditionFailure("rate limit")
    } catch let error as Failure {precondition(error.localizedDescription.contains("利用上限"))}
    print("PASS Jev URLSession / models / intent / evaluation / rate limit")
}
