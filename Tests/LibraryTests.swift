import Foundation

func checkLibrary(_ dir: URL) throws {
    try checkExpiredTrash(dir)
    var route = PanelDestination.session
    precondition(route.operation("ファイラーを閉じて",spoken:true) == nil)
    route = route.toggled
    precondition(route.operation("ファイラーを閉じて。",spoken:true)?.intent == .hideFiles)
    precondition(route.operation("ファイラーを開いて",spoken:false)?.intent == .files)
    precondition(route.operation("これは何ですか",spoken:true)?.intent == .unknown)
    precondition(route.toggled == .session)
    print("PASS explicit panel destination / filer / unknown stays in Takt")
    let commands:[(String,TaktIntent)] = [
        ("ここから分岐して",.fork),("親に戻って",.parentBranch),("メインに戻る",.mainBranch),
        ("合流して",.mergeReview),("Ｄｉｆｆを拡大して。",.expandDiff),("左右比較を閉じて",.closeDiff),
        ("選択範囲を引用して",.citeSelection),("プレビューを開いて",.preview),("図解を開いて",.diagram),
        ("ファイルツリーを隠して",.hideFiles),("合流して送信して",.unknown)]
    for (text,intent) in commands {
        precondition(OperationRequest.parse(text,spoken:true).intent == intent)
    }
    let root = ThreadNode(id:"main",title:"メイン",parent:"",head:"",fork:"")
    let one = ThreadNode(id:"a",title:"設計",parent:"main",head:"",fork:"")
    let two = ThreadNode(id:"b",title:"設計",parent:"a",head:"",fork:"")
    let tree = History(branches:[root,one,two],current:one)
    var conversation = tree
    conversation.messages = (0...21).map {Message(id:String($0),body:"説明\n続き",origin:root.id,role:"user")}
    for (phrase,purpose) in [("質問用に分岐",BranchPurpose.ask),("調査用に分岐して",.explore),("レビュー 用に分岐して。",.review),("別案として分岐",.alternative)] {
        let request = OperationRequest.parse(phrase,spoken:true)
        let points = request.targets(Library(),hosts:[],history:conversation)
        precondition(request.intent.forkPurpose == purpose && request.needsTarget)
        precondition(points.count == 20 && request.preferred(points) == "a/21" && points.last?.id == "a/2")
        precondition(request.targets(Library(),hosts:[],history:tree).isEmpty)
        let vague = "さっきの件で話を分けたい"
        let parsed = OperationRequest.parse(vague,spoken:true)
        precondition(parsed.intent == .unknown)
        precondition(request.resolvedTarget(points,parsed:parsed,input:vague,selection:"").isEmpty)
        precondition(request.resolvedTarget([points[0]],parsed:parsed,input:vague,selection:"").isEmpty)
        precondition(request.resolvedTarget(points,parsed:parsed,input:vague,selection:points[1].id) == points[1].id)
        precondition(request.resolvedTarget(points,parsed:request,input:phrase,selection:"") == "a/21")
        var moved = conversation
        moved.current = two
        let changed = request.targets(Library(),hosts:[],history:moved)
        precondition(!changed.contains{$0.id == points[1].id})
        precondition(request.resolvedTarget(changed,parsed:parsed,input:vague,selection:points[1].id).isEmpty)
    }
    precondition(OperationRequest.parse("レビュー用に分岐して送信して",spoken:true).intent == .unknown)
    print("PASS Jev intent only / single and multiple targets / stale selection / local default")
    print("PASS spoken fork / purpose / recent source / changed branch / compound request")
    let other = ThreadNode(id:"c",title:"別の枝",parent:"main",head:"",fork:"")
    let reordered = History(branches:[root,one,other,two],current:one)
    var trail = BranchTrail()
    var focus = History(branches:reordered.branches,current:root)
    precondition(trail.next(in:focus) == nil)
    trail.remember(History(branches:focus.branches,current:two))
    precondition(trail.next(in:focus) == one && trail.next(in:tree) == two)
    trail.remember(History(branches:focus.branches,current:other))
    precondition(trail.next(in:focus) == other && trail.next(in:tree) == two)
    focus.branches.removeAll{$0.id == other.id}
    precondition(trail.next(in:focus) == nil)
    precondition(OperationRequest.parse("さっきの分岐に戻って",spoken:true).intent == .returnToChild)
    print("PASS branch return / nested path / latest sibling / missing child / voice")
    let ids = reordered.orderedBranches().map{$0.0.id}
    precondition(ids == ["main","a","b","c"])
    precondition(reordered.orderedBranches(collapsed:["a"]).map{$0.0.id} == ["main","a","c"])
    precondition(NavigationStep.adjacent(ids,current:"main",forward:false) == nil)
    precondition(NavigationStep.adjacent(ids,current:"c",forward:true) == nil)
    precondition(NavigationStep.adjacent(ids,current:"b",forward:false) == "a")
    precondition(NavigationStep.adjacent(ids,current:nil,forward:true) == "main")
    precondition(NavigationStep.adjacent(ids,current:"hidden",forward:false) == "c")
    precondition(OperationRequest.parse("次の分岐を開いて",spoken:true).intent == .nextBranch)
    precondition(OperationRequest.parse("前のファイルへ",spoken:true).intent == .previousFile)
    precondition(OperationRequest.parse("次のセッションを開いて",spoken:true).intent == .nextSession)
    print("PASS navigation order / folded subtree / bounds / relative voice commands")
    let ambiguous = OperationRequest.parse("設計の分岐を開いて",spoken:true)
    let candidates = ambiguous.targets(Library(),hosts:[],history:tree)
    precondition(ambiguous.intent == .openBranch && candidates.count == 2 && ambiguous.preferred(candidates).isEmpty)
    let qualified = OperationRequest.parse("メインの設計の分岐に切り替えて",spoken:true)
    precondition(qualified.preferred(qualified.targets(Library(),hosts:[],history:tree)) == one.id)
    precondition(qualified.targets(Library(),hosts:[],history:History()).isEmpty)
    print("PASS voice navigation / named branches / ambiguity / review only / comparison / preview")
    try checkSessionFile(dir)
    for remote in [false,true] {
        let db = Notebook(url:dir.appendingPathComponent(remote ? "first-remote.db":"first-local.db"))
        let folder = RemoteFolder(registration:"r",server:"host",label:"dev",path:"/fixture")
        let fresh = try db.library(remote ? .remote(folder):.add(folder.path))
        let base = fresh.current!
        precondition(fresh.spaces.first?.name == "fixture" && base.title == "開発メモ")
        precondition(fresh.nextSessionTitle(in:base.space) == "セッション 1")
        let numbered = try db.library(.create(base.space,"セッション１"))
        precondition(numbered.nextSessionTitle(in:base.space) == "セッション 2")
        let second = try db.library(.create(base.space,numbered.nextSessionTitle(in:base.space)))
        precondition(second.current?.title == "セッション 2" && second.nextSessionTitle(in:base.space) == "セッション 3")
        precondition(second.nextSessionTitle(in:"other") == "セッション 1")
        print("PASS automatic workspace and session names / width variants / per workspace",remote)
        for agent:Harness? in [.pi,.codex,nil] {
            let created = try db.library(.create(base.space,"質問",agent)).current!
            let reopened = Notebook(url:db.url)
            let session = try reopened.library(.load("")).current!
            let h = try reopened.history(session.path,session:session)
            precondition(created == session && h.recipient == agent && h.branches.count == 1)
            precondition(h.messages.isEmpty && h.runs.isEmpty && h.saved == nil)
        }
        let original = try db.history(base.path,session:base)
        precondition(original.recipient == nil && original.messages.isEmpty)
    }
    print("PASS initial recipient / local and remote / fresh database / no auto send / isolation")
    try checkPartialFork(dir)
    try checkEmptyWorkspace(dir)
    try checkRevealPath(dir)
    try checkRepeatedMerge(dir)
    let names = Notebook(url:dir.appendingPathComponent("intent.db"))
    let local = try names.library(.add("/one/Takt")).current!
    let duplicate = try names.library(.add("/two/Takt"))
    let request = OperationRequest.parse("Ｔａｋｔ にセッションを追加して。",spoken:true)
    let targets = request.targets(duplicate,hosts:[])
    precondition(request.intent == .newSession && targets.count == 2 && request.preferred(targets).isEmpty)
    precondition(OperationRequest.spokenTarget("Ｔａｋｔ",in:targets) == nil)
    precondition(OperationRequest.spokenTarget("２ 番。",in:targets) == targets[1].id)
    precondition(OperationRequest.spokenTarget("二番",in:targets) == targets[1].id)
    precondition(OperationRequest.spokenTarget("1番目",in:targets) == targets[0].id)
    precondition(OperationRequest.spokenTarget("Takt",in:[targets[0]]) == targets[0].id)
    for phrase in ["0番","3番","-1","1番を削除","1番と2番",""] {
        precondition(OperationRequest.spokenTarget(phrase,in:targets) == nil)
    }
    print("PASS spoken targets / ordinal / duplicate / compound / out of range")
    let scope = ReferenceScope(session:"s",branch:"b",host:"remote",root:"/demo",rexSession:"r",block:"one")
    let fileTree = ["Sources","Sources/Player.swift","Tests/Player.swift"].map {
        OperationRequest.TreeItem(path:$0,file:$0.contains("/"),scope:scope)
    }
    for (phrase,expected) in [("Sources フォルダを開いて",1),("Player.swiftを開いて",2),("Player のファイルを開いて",2),("Player ドット Swift ファイルを開いて",2),("Sources/Player.swiftを開いて",1),("../Player.swiftを開いて",0)] {
        let action = OperationRequest.parse(phrase,spoken:true)
        let matches = action.targets(duplicate,hosts:[],tree:fileTree)
        precondition(matches.count == expected)
        if expected == 2 {
            precondition(action.preferred(matches).isEmpty)
            precondition(OperationRequest.spokenTarget("二番",in:matches) == fileTree[2].id)
        }
    }
    var moved = scope
    moved.block = "two"
    precondition(OperationRequest.TreeItem(path:fileTree[1].path,file:true,scope:moved).id != fileTree[1].id)
    precondition(OperationRequest.parse("v1.0のセッションを開いて",spoken:true).intent == .openSession)
    print("PASS named tree operation / folder / ambiguity / relative path / terminal change")
    let named = try names.library(.create(local.space,"設計確認"))
    let open = OperationRequest.parse("設計確認を開いて。",spoken:true)
    precondition(open.intent == .openSession && open.preferred(open.targets(named,hosts:[])) == named.current?.id)
    let twins = try names.library(.create(local.space,"設計 確認"))
    let remove = OperationRequest.parse("設計確認のセッションを削除して",spoken:true)
    precondition(remove.intent == .removeSession)
    for action in [open,remove] {
        let choices = action.targets(twins,hosts:[])
        precondition(choices.count == 2 && action.preferred(choices).isEmpty)
        precondition(OperationRequest.spokenTarget("二番",in:choices) == choices[1].id)
        for choice in choices {
            let session = twins.sessions.first{$0.id == choice.id}!
            let label = twins.sessionLabel(session)
            precondition(label != session.title && choice.label.hasPrefix(label+"  /  "))
        }
    }
    let remaining = try names.library(.trash(.session(twins.current!)))
    precondition(remaining.sessionLabel(named.current!) == "設計確認")
    print("PASS duplicate voice names / explicit selection / shared labels / trash")
    precondition(OperationRequest.parse("Taktのワークスペースを削除して",spoken:false).intent == .unknown)
    precondition(OperationRequest.parse("Taktのワークスペースを削除して。",spoken:true).intent == .removeSpace)
    let machine = OperationRequest.parse("devbox にワークスペースを追加して",spoken:true)
    precondition(machine.targets(named,hosts:[RexHost(id:"1",label:"devbox")]).first?.id == "remote:1")
    print("PASS named voice operations / identical targets / spoken deletion / remote selection")
    let store = Notebook(url:dir.appendingPathComponent("spaces.db"))
    let path = dir.appendingPathComponent("テスト").path
    _ = try store.read(path,adding:"古いメモ")
    let first = try store.library(.load(path)).current!
    let a = try store.history(path,session:first)
    precondition(a.messages.map(\.body) == ["古いメモ"])
    let second = try store.library(.create(first.space,"次の作業")).current!
    let b = try store.history(path,session:second)
    precondition(b.messages.isEmpty)
    _ = try store.history(path,.append(b.current!,"新規","memo"),session:second)
    let reopened = try store.library(.load(path))
    precondition(reopened.current == second && reopened.children(first.space).count == 2)
    let removed = try store.library(.trash(.session(first)))
    precondition(removed.current == second)
    for stale in [Library.TrashTarget.workspace(first.space,[first]),.workspace(first.space,[first,second]),.session(first)] {
        do {
            _ = try store.library(.trash(stale))
            fatalError("stale trash confirmation")
        } catch is Failure {}
    }
    let unchanged = try store.library(.load(path))
    precondition(unchanged.children(first.space) == [second])
    print("PASS trash / replaced member / stale count / repeated request / rollback")
    let gone = try store.library(.trash(.workspace(first.space,[second])))
    precondition(gone.current == nil)
    do {
        _ = try store.history(path,session:second)
        fatalError("trashed workspace was accessible")
    } catch is Failure {}
    let restored = try store.library(.restore(first.space))
    precondition(restored.current == second && restored.children(first.space).count == 1)
    _ = try store.library(.restore(first.id))
    let old = try store.history(path,session:first)
    let new = try store.history(path,session:second)
    precondition(old.messages.map(\.body) == ["古いメモ"] && new.messages.map(\.body) == ["新規"])
    let another = try store.library(.add(path+"2"))
    precondition(another.spaces.count == 2 && another.current?.path == path+"2")
    _ = try store.library(.trash(.session(first)))
    _ = try store.library(.create(first.space,first.title))
    let conflict = try store.library(.create(first.space,first.title+"（復元）"))
    let suggestion = conflict.restoreSuggestion(first)!
    precondition(suggestion.hasSuffix("（復元 2）") && Library.titleKey("ＡＢ") == Library.titleKey("ab"))
    do {_ = try store.library(.restore(first.id));fatalError("duplicate restore")} catch is Failure {}
    _ = try store.library(.create(first.space,suggestion))
    do {_ = try store.library(.restore(first.id,asName:suggestion));fatalError("stale suggestion")} catch is Failure {}
    let result = try store.library(.restore(first.id,asName:"復元した会話"))
    let recovered = result.children(first.space).first{$0.id == first.id}!
    let recoveredHistory = try store.history(path,session:recovered)
    precondition(recovered.title == "復元した会話" && recoveredHistory.messages.map(\.body) == ["古いメモ"])
    print("PASS restore conflict / stale suggestion / history preservation")
    print("PASS session isolation / startup / nested trash / restore / two workspaces")
}

private func checkSessionFile(_ dir:URL) throws {
    let db = Notebook(url:dir.appendingPathComponent("exchange.db"))
    let path = "/private/fixture/work"
    let a = try db.library(.add(path)).current!
    let root = try db.history(path,session:a).current!
    let main = try db.history(path,.append(root,"文\n🌙","memo"),session:a).current!
    let branch = try db.history(path,.fork(main,main.head,"検討",.review),session:a).current!
    let child = try db.history(path,.append(branch,"理由","memo"),session:a).current!
    let original = try db.history(path,.merge(child,main,"結論"),session:a)
    let snapshot = try db.mergeSnapshot(original.current!.head,session:a)
    precondition(snapshot.messages.map(\.body) == ["理由"])
    precondition(branch.purpose == .review && main.purpose == nil)
    let revisited = try db.history(path,.select(child.id),session:a)
    precondition(revisited.alreadyMerged)
    let extended = try db.history(path,.append(child,"追加","memo"),session:a)
    let fixed = try db.mergeSnapshot(original.current!.head,session:a)
    precondition(!extended.alreadyMerged && fixed.messages.count == 1)
    precondition(extended.lastMergedHead == child.head && revisited.alreadyMerged)
    let range = MergeRange(source:extended.current!,messages:extended.messages,after:extended.lastMergedHead)
    precondition(range.additions.map(\.body) == ["追加"] && range.all.map(\.body) == ["理由","追加"])
    let additionPrompt = try MergeSummary.prompt(range.additions,source:child,selected:Set(range.additions.map(\.id)))
    precondition(additionPrompt.contains("追加") && !additionPrompt.contains("理由"))
    precondition(MergeMode.full.draft(source:child,messages:range.additions) == "メモ\n追加")
    let mergeOptions = OperationRequest.mergeTargets(range.all)
    for phrase in ["二番と一番","１番から２番まで。","1、2","1番目と2番目"] {
        let picked = OperationRequest.spokenMessages(phrase,in:mergeOptions)!
        precondition(MergeMode.decisions.draft(source:child,messages:extended.messages,selected:picked) == "• 理由\n• 追加")
    }
    let recent = OperationRequest.mergeTargets(range.additions)
    precondition(OperationRequest.spokenMessages("1番",in:recent) == Set(range.additions.map(\.id)))
    for invalid in ["","0番","2番から1番","1番と","1番と1番","1番から3番","1番から2番と2番","合流して","1番から","1番と削除"] {
        precondition(OperationRequest.spokenMessages(invalid,in:mergeOptions) == nil)
    }
    print("PASS spoken merge / numbered set / range / chronology / incremental scope / reject invalid whole choice")
    print("PASS incremental merge / skip previous messages / full transcript and agent summary")
    let chosen:Set<String> = [child.head]
    precondition(MergeMode.selected.draft(source:child,messages:extended.messages,selected:chosen) == "メモ\n理由")
    precondition(MergeMode.decisions.draft(source:child,messages:extended.messages,selected:chosen) == "• 理由")
    precondition(MergeMode.full.draft(source:child,messages:extended.messages) == "メモ\n理由\n\nメモ\n追加")
    precondition(MergeMode.reference.draft(source:child,messages:extended.messages) == "参照 · 検討")
    let returned = try db.history(path,.select(main.id),session:a)
    let command = OperationRequest.parse("合流元を開いて。",spoken:true)
    precondition(command.intent == .mergeSource && command.needsTarget)
    let options = command.targets(Library(),hosts:[],history:returned)
    precondition(options.count == 1 && command.preferred(options) == fixed.id)
    precondition(fixed.source(in:returned) == extended.current && fixed.source(in:extended) == nil)
    var two = returned
    two.messages.append(Message(id:"latest",body:"次の結論",origin:main.id,role:"merge"))
    let choices = command.targets(Library(),hosts:[],history:two)
    precondition(choices.map(\.id) == ["latest",fixed.id] && command.preferred(choices) == "latest")
    precondition(command.targets(Library(),hosts:[],history:History()).isEmpty)
    print("PASS spoken merge history / newest first / historical snapshot / current branch / unrelated thread")
    let b = try db.library(.create(a.space,"別")).current!
    let blank = try db.history(path,session:b).current!
    _ = try db.history(path,.append(blank,"not-in-export","memo"),session:b)
    let saved = ComposerDraft(text:"private-draft",quote:"引用")
    _ = try db.history(path,.saveDraft(original.current!,nil,saved),session:a)
    let reopened = try Notebook(url:db.url).history(path,session:a)
    precondition(reopened.saved == saved)
    do {_ = try db.history(path,.saveDraft(original.current!,nil,nil),session:a);fatalError("stale draft")} catch is Failure {}
    let isolated = try db.history(path,.select(child.id),session:a)
    precondition(isolated.saved == nil)
    _ = try db.history(path,.select(main.id),session:a)
    let bytes = try SessionFile.export(a,from:db.url)
    let string = String(decoding:bytes,as:UTF8.self)
    precondition(!string.contains("private-draft") && !string.contains("not-in-export") && !string.contains(path))
    let file = try SessionFile(bytes)
    precondition(file.count == 4 && file.branches == 2)
    for bad in [bytes+bytes,Data(string.replacingOccurrences(of:"review",with:"invalid").utf8),Data(string.replacingOccurrences(of:"\"version\":\"3\"",with:"\"version\":\"9\"").utf8),
                Data(string.replacingOccurrences(of:"\"fork\":\""+main.head+"\"",with:"\"fork\":\""+child.head+"\"").utf8)] {
        do {_ = try SessionFile(bad);fatalError("invalid archive accepted")} catch is Failure {}
    }
    let copy = try db.library(.importCopy(b,file)).current!
    let history = try db.history(path,session:copy)
    precondition(copy.id != a.id && history.current?.id != original.current?.id && history.runs.isEmpty)
    precondition(history.messages.map(\.body) == ["文\n🌙","結論"])
    let fork = try db.history(path,.select(history.branches[1].id),session:copy)
    precondition(fork.current?.purpose == .review && fork.alternative == nil)
    precondition(fork.messages.map(\.body) == ["文\n🌙","理由","追加"])
    let restoredRef = try db.mergeSnapshot(history.current!.head,session:copy)
    precondition(restoredRef.messages.map(\.body) == ["理由"])
    do {_ = try db.mergeSnapshot(history.current!.head,session:a);fatalError("cross session")} catch is Failure {}
    print("PASS merge modes / immutable reference / JSONL reference remap / scope")
    precondition(!fork.alreadyMerged)
    let intact = try db.history(path,session:a)
    precondition(intact.current == original.current)
    let changed = try db.history(path,.append(intact.current!,"別の文","memo"),session:a)
    precondition(changed.saved == saved)
    let sent = try db.history(path,.begin(changed.current!,UUID().uuidString,saved.message,.pi,"fixture",false),session:a)
    precondition(sent.saved == nil)
    var tray = ContextTray()
    tray.add("A.swift [コード 2 行目]\n日本語")
    tray.add("B.swift [Diff HEAD 5 行目]\nold",source:QuoteSource(path:"B.swift",diff:true,content:"-old"))
    tray.add(tray.items[0].text)
    tray.apply(.pin(1))
    precondition(tray.items.count == 2)
    let multiple = ComposerDraft(text:"比較",tray:tray)
    let stored = try db.history(path,.saveDraft(sent.current!,nil,multiple),session:a)
    precondition(stored.saved == multiple)
    let memo = try db.history(path,.append(sent.current!,multiple.message,"memo"),session:a)
    tray.consume()
    precondition(tray.items.count == 1 && memo.saved == ComposerDraft(text:"",tray:tray))
    tray.apply(.pin(0))
    tray.apply(.clearTemporary)
    precondition(tray.items.isEmpty)
    let single = ComposerDraft(text:"legacy",quote:"quote")
    _ = try db.history(path,.saveDraft(memo.current!,memo.saved,single),session:a)
    try Connection(db.url).run("DELETE FROM draft_context WHERE branch=?",[memo.current!.id])
    let legacy = try db.history(path,session:a)
    precondition(legacy.saved == single)
    print("PASS multiple citations / deduplication / pins / legacy quote")
    print("PASS explicit draft / branch isolation / stale update / consumption")
    print("PASS JSONL exchange / isolation / remapped graph / version and cycle rejection")
}

func checkExpiredTrash(_ dir:URL) throws {
    let store = Notebook(url:dir.appendingPathComponent("expiry.db"))
    let path = dir.appendingPathComponent("expiry-fixture").path
    try FileManager.default.createDirectory(atPath:path,withIntermediateDirectories:true)
    let file = URL(fileURLWithPath:path).appendingPathComponent("keep.txt")
    try Data("keep".utf8).write(to:file)
    _ = try store.read(path,adding:"legacy")
    let first = try store.library(.load(path)).current!
    let base = try store.history(path,session:first)
    let branch = try store.history(path,.fork(base.current!,base.current!.head,"分岐"),session:first)
    let child = try store.history(path,.append(branch.current!,"変更","memo"),session:first)
    _ = try store.history(path,.merge(child.current!,child.parent!,"要約"),session:first)
    let second = try store.library(.create(first.space,"保留")).current!
    let start = try store.history(path,session:second)
    let pending = try store.history(path,.begin(start.current!,"pending","質問",.pi,"fixture",false),session:second)
    _ = try store.library(.trash(.session(first)))
    let db = try Connection(store.url)
    try db.run("UPDATE local_sessions SET deleted=datetime('now','-29 days') WHERE id=?",[first.id])
    let recent = try store.library(.load(path),collectExpired:true)
    precondition(recent.sessions.count == 2)
    try db.run("UPDATE local_sessions SET deleted=datetime('now','-30 days') WHERE id=?",[first.id])
    let off = try store.library(.load(path))
    precondition(off.sessions.count == 2)
    try db.run("UPDATE takt_branches SET fork=? WHERE id=?",[base.current!.head,start.current!.id])
    do {
        _ = try store.library(.load(path),collectExpired:true)
        fatalError("removed referenced history")
    } catch is Failure {}
    let intact = try db.run("SELECT id FROM takt_messages WHERE id=?",[base.current!.head])
    let intactSessions = try store.library(.load(path))
    precondition(intact.count == 1 && intactSessions.sessions.count == 2)
    try db.run("UPDATE takt_branches SET fork=NULL WHERE id=?",[start.current!.id])
    print("PASS cross-session reference rollback")
    let collected = try store.library(.load(path),collectExpired:true)
    precondition(collected.sessions.count == 1 && collected.current == second)
    for table in ["pilot_notes","takt_merges"] {
        let rows = try db.run("SELECT 1 FROM "+table)
        precondition(rows.isEmpty)
    }
    _ = try store.library(.trash(.workspace(first.space,[second])))
    try db.run("UPDATE local_spaces SET deleted=datetime('now','-31 days')")
    let protected = try store.library(.load(path),collectExpired:true)
    precondition(protected.spaces.count == 1 && protected.sessions.count == 1)
    _ = try store.library(.restore(first.space))
    let closed = try store.history(path,.acknowledgeInterrupted(pending.current!,"pending"),session:second)
    precondition(closed.runs[pending.current!.head]?.outcome == "unresolved")
    precondition(closed.messages.map(\.id) == pending.messages.map(\.id))
    do {
        _ = try store.history(path,.acknowledgeInterrupted(pending.current!,"pending"),session:second)
        fatalError("duplicate close")
    } catch is Failure {}
    print("PASS unresolved run / explicit close / unchanged conversation / replay refusal")
    _ = try store.library(.trash(.workspace(first.space,[second])))
    try db.run("UPDATE local_spaces SET deleted=datetime('now','-31 days')")
    let empty = try store.library(.load(path),collectExpired:true)
    let reopened = try store.library(.load(path))
    precondition(empty.spaces.isEmpty && reopened.spaces.isEmpty)
    let remaining = try db.run("SELECT id FROM takt_messages UNION SELECT id FROM agent_runs UNION SELECT id FROM takt_branches")
    let fk = try db.run("PRAGMA foreign_key_check")
    let content = try Data(contentsOf:file)
    precondition(remaining.isEmpty && fk.isEmpty && content == Data("keep".utf8))
    print("PASS trash opt-in / 29 and 30 days / merge / pending hold / restart / workspace file")
}

func checkVisualRestart(_ token:UUID? = nil) throws {
    let id = token ?? UUID()
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("takt-visual-"+id.uuidString)
    let db = Notebook(url:dir.appendingPathComponent("reader.sqlite"))
    if token != nil {
        let session = try db.library(.load("")).current!
        let parent = try db.history(session.path,session:session)
        precondition(parent.recipient == .codex)
        precondition(parent.previousMerge == "確認済みの結論")
        precondition(RequestPreset.resolve(draft:"合流した案を実装して。",sources:[],canEdit:true) == .mergePlan)
        precondition(RequestPreset.resolve(draft:"合流した内容を図にして",sources:[],canEdit:false) == .mergeVisual)
        precondition(RequestPreset.resolve(draft:"合流した案を実装しないで",sources:[],canEdit:true) == .standard)
        precondition(parent.messages.count == 3 && parent.messages.last?.body == "確認済みの結論")
        let saved = try db.savedPages(session,history:parent)
        precondition(saved.active == 2 && saved.entries[2]?.0 == parent.messages[0].id && saved.entries[3]?.0 == parent.messages[1].id)
        let child = parent.branches.first{!$0.parent.isEmpty}!
        precondition(parent.collapsed == [parent.current!.id] && parent.trail.next(in:parent) == child)
        let branch = try db.history(session.path,.select(child.id),session:session)
        precondition(branch.collapsed.isEmpty && branch.recipient == .pi && branch.previousMerge == nil)
        let inheritedMerge = History(current:child,messages:parent.messages)
        precondition(inheritedMerge.previousMerge == nil && inheritedMerge.latestMerge == nil)
        var later = parent
        let root = parent.current!
        later.messages.append(Message(id:"new",body:"別の結論",origin:root.id,role:"merge"))
        later.messages.append(Message(id:"follow",body:"別の話",origin:root.id,role:"user"))
        precondition(later.latestMerge == nil)
        later.current = ThreadNode(id:root.id,title:root.title,parent:root.parent,head:"follow",fork:root.fork)
        precondition(later.previousMerge == nil && later.latestMerge == "別の結論")
        later.current = ThreadNode(id:child.id,title:child.title,parent:root.id,head:"follow",fork:"follow")
        precondition(later.latestMerge == nil)
        precondition(RequestPreset.requestsLatestMerge(" 最新の合流を 実装して。"))
        precondition(RequestPreset.resolve(draft:"最新の合流を図にして",sources:[],canEdit:false) == .mergeVisual)
        precondition(!RequestPreset.requestsLatestMerge("最新の合流を実装しないで"))
        precondition(!RequestPreset.requestsLatestMerge("直前の合流を実装して"))
        print("PASS latest merge / same branch / stale head / explicit voice")
        let returned = try db.history(session.path,.select(parent.current!.id),session:session)
        precondition(returned.trail.next(in:returned) == child && returned.collapsed.isEmpty)
        let page = try db.savedPages(session,history:branch)
        precondition(page.active == 3 && page.entries.count == 1 && page.entries[3]?.0 == child.head)
        let other = try db.library(.create(session.space,"別の会話")).current!
        let otherHistory = try db.history(other.path,session:other)
        precondition(otherHistory.recipient == nil)
        precondition(otherHistory.collapsed.isEmpty && otherHistory.trail.next(in:otherHistory) == nil)
        do {
            _ = try db.history(other.path,.fold(otherHistory.current!,parent.current!.id,true),session:other)
            fatalError("foreign branch")
        } catch is Failure {}
        let isolated = try db.savedPages(other,history:branch)
        precondition(isolated.entries.isEmpty)
        return
    }
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
    defer {try? FileManager.default.removeItem(at:dir)}
    let session = try db.library(.add(dir.path)).current!
    let main = try db.history(dir.path,session:session).current!
    _ = try db.history(dir.path,.recipient(main,nil,.codex),session:session)
    do {
        _ = try db.history(dir.path,.recipient(main,nil,.pi),session:session)
        fatalError("stale recipient")
    } catch is Failure {}
    do {
        _ = try db.history(dir.path,.begin(main,"mismatch","test",.pi,"fixture",false,verifyRecipient:true),session:session)
        fatalError("wrong recipient")
    } catch is Failure {}
    let unchanged = try db.history(dir.path,session:session)
    precondition(unchanged.messages.isEmpty && unchanged.runs.isEmpty && unchanged.recipient == .codex)
    let diagram = try String(contentsOfFile:"Skills/takt-artifact/SKILL.md",encoding:.utf8)
    let json = try String(contentsOfFile:"Skills/takt-artifact/references/preview.json",encoding:.utf8)
    let preview = "```takt-artifact\n"+json+"```"
    let first = try db.history(dir.path,.append(main,diagram,"Codex"),session:session).current!
    let parent = try db.history(dir.path,.append(first,preview,"Pi"),session:session).current!
    var state = ReaderState(host:"fixture",path:"",diff:false,visible:false,changesOnly:true,expanded:[],selection:nil,digest:nil,x:0,y:0)
    state.visual = .init(message:first.head,artifact:VisualReply(diagram).items[0].id)
    state.otherVisuals = [.init(message:parent.head,artifact:VisualReply(preview).items[0].id)]
    try db.saveReader(state,session:session,branch:parent.id)
    let fork = try db.history(dir.path,.fork(parent,parent.head,"代替案"),session:session).current!
    let inherited = try db.history(dir.path,session:session)
    precondition(inherited.recipient == .codex)
    let memo = try db.history(dir.path,.recipient(fork,.codex,nil),session:session)
    precondition(memo.recipient == nil)
    _ = try db.history(dir.path,.recipient(fork,nil,.pi),session:session)
    let child = try db.history(dir.path,.append(fork,preview,"Pi"),session:session).current!
    state.visual = .init(message:child.head,artifact:VisualReply(preview).items[0].id)
    state.otherVisuals = nil
    try db.saveReader(state,session:session,branch:child.id)
    let merged = try db.history(dir.path,.merge(child,parent,"確認済みの結論"),session:session)
    _ = try db.history(dir.path,.fold(merged.current!,parent.id,true),session:session)
    let process = Process()
    process.executableURL = Bundle.main.executableURL
    process.arguments = ["--visual-restart",id.uuidString]
    try process.run()
    process.waitUntilExit()
    precondition(process.terminationStatus == 0)
    print("PASS latest merge / parent only / restored conclusion / explicit spoken request")
    print("PASS recipient / stale update / fork inheritance / memo reset / merge / new process / isolation")
    print("PASS new process / collapsed tree / reopen ancestors / previous child / session isolation")
    print("PASS new process / session / fork / merge / offline diagram and preview versions")
}

private func checkPartialFork(_ dir:URL)throws {
    let db = Notebook(url:dir.appendingPathComponent("partial-fork.sqlite"))
    let path = "/partial"
    let root = try db.history(path).current!
    let ledger = RunLedger(url:db.url,id:UUID().uuidString)
    let active = try db.history(path,.begin(root,ledger.id,"質問",.pi,"session",false)).current!
    try ledger.checkpoint("説明の途中です。")
    let live = try db.history(path)
    precondition(live.lastPartial == nil)
    let stopped = try db.history(path,.finish(active,ledger.id,"中断",.cancelled))
    let excerpt = stopped.lastPartial!
    let item = excerpt.quote(excerpt.text.range(of:"途中"))!
    precondition(item.text.contains("未確定") && item.text.hasSuffix("\n途中") && !item.pinned)
    var stale = excerpt
    stale.partialRun = "other"
    do {
        _ = try db.history(path,.fork(stopped.current!,excerpt.id,"stale",.ask,partial:(stale,item.text)))
        fatalError("wrong run accepted")
    } catch is Failure {}
    let fork = try db.history(path,.fork(stopped.current!,excerpt.id,"質問",.ask,partial:(excerpt,item.text)))
    let reopened = try Notebook(url:db.url).history(path)
    precondition(reopened.current == fork.current && reopened.branches.count == 2 && reopened.saved?.quote == item.text)
    precondition(reopened.lastPartial == nil && reopened.messages.last?.id == active.head)
    let parent = try db.history(path,.select(root.id))
    precondition(parent.saved == nil && parent.messages.last?.role == "status" && parent.lastPartial?.text == excerpt.text)
    precondition(TaktIntent.local("中断した回答を引用して") == .quotePartial)
    print("PASS partial answer / selected text / fork draft / stale rollback / parent isolation")
}

private func checkEmptyWorkspace(_ dir:URL)throws {
    for remote in [false,true] {
        let db = Notebook(url:dir.appendingPathComponent(remote ? "empty-remote.db":"empty-local.db"))
        let other = try db.library(.add("/different")).current!
        let folder = RemoteFolder(registration:"dev",server:"host",label:"dev",path:"/empty")
        let open:Library.Action = remote ? .remote(folder):.add(folder.path)
        let original = try db.library(open).current!
        let branch = try db.history(original.path,session:original).current!
        _ = try db.history(original.path,.append(branch,"保管中","memo"),session:original)
        let sibling = try db.library(.create(original.space,"確認")).current!
        let removed = try db.library(.trash(.session(sibling)))
        precondition(removed.current == original)
        _ = try db.library(.trash(.session(original)))
        let cold = try db.library(.load(original.path))
        precondition(cold.current == other && cold.children(original.space).isEmpty)
        let fresh = try db.library(open).current!
        precondition(fresh.space == original.space && fresh.id != original.id && fresh.scope != original.scope)
        let blank = try db.history(fresh.path,session:fresh)
        precondition(blank.messages.isEmpty && blank.saved == nil && blank.recipient == nil)
        let repeatOpen = try Notebook(url:db.url).library(open)
        precondition(repeatOpen.current == fresh && repeatOpen.children(original.space).count == 1)
        _ = try db.library(.restore(original.id))
        let prior = try db.history(original.path,session:original)
        precondition(prior.messages.map(\.body) == ["保管中"])
    }
    print("PASS explicit empty workspace reopen / local and remote / sibling priority / trash preserved")
}

private func checkRevealPath(_ dir:URL)throws {
    let db = Notebook(url:dir.appendingPathComponent("reveal.sqlite"))
    let path = "/fixture/tree"
    func run(_ action:History.Action = .open)throws -> History {try db.history(path,action)}
    let root = try run().current!
    let main = try run(.append(root,"main","user")).current!
    let side = try run(.fork(main,main.head,"別の枝")).current!
    _ = try run(.fork(side,side.head,"別の子"))
    _ = try run(.select(main.id))
    let child = try run(.fork(main,main.head,"子")).current!
    let leaf = try run(.fork(child,child.head,"孫")).current!
    for id in [main.id,child.id,side.id] {_ = try run(.fold(leaf,id,true))}
    do {_ = try run(.reveal(main));fatalError("stale reveal")} catch is Failure {}
    let before = try run()
    precondition(before.collapsed == [main.id,child.id,side.id])
    _ = try run(.reveal(leaf))
    let after = try run()
    precondition(after.current == leaf && after.collapsed == [side.id])
    precondition(after.messages.map(\.id) == before.messages.map(\.id))
    precondition(BranchOutline(after).selection == leaf.id)
    precondition(TaktIntent.local("現在地を表示して") == .revealBranch)
    precondition(TaktIntent.local("この分岐を折りたたんで") == .foldBranch)
    print("PASS voice branch reveal / ancestors only / sibling fold preserved / stale guard")
}

private func checkRepeatedMerge(_ dir:URL)throws {
    let store = Notebook(url:dir.appendingPathComponent("repeat.sqlite"))
    let path = "/test/repeated"
    let session = try store.library(.add(path)).current!
    let main = try store.history(path,session:session).current!
    var parent = try store.history(path,.append(main,"start","memo"),session:session).current!
    var branch = try store.history(path,.fork(parent,parent.head,"検討"),session:session).current!
    for i in 1...3 {
        let text = "追加分 "+String(i)
        let updated = try store.history(path,.append(branch,text,"memo"),session:session)
        let current = updated.current!
        let range = MergeRange(source:current,messages:updated.messages,after:updated.lastMergedHead)
        precondition(range.all.count == i && range.additions.map(\.body) == [text])
        let merged = try store.history(path,.merge(current,parent,text),session:session)
        precondition(merged.messages.filter{$0.role == "merge"}.count == i)
        parent = merged.current!
        let reopened = try Notebook(url:store.url).history(path,.select(current.id),session:session)
        precondition(reopened.alreadyMerged && reopened.lastMergedHead == current.head)
        branch = reopened.current!
    }
    print("PASS three incremental merges / newest boundary / reopen / no repeated messages")
}
