import AVFoundation
import Combine
import os
import AppKit
import SwiftUI
@main struct Render {
 @MainActor static func main() throws {
    _ = NSApplication.shared
    precondition(JapaneseAssets.preferredIndex([.missing,.installed]) == 1)
    precondition(JapaneseAssets.preferredIndex([.downloading,.installed]) == 1)
    precondition(JapaneseAssets.preferredIndex([.missing,.downloading]) == 1)
    precondition(JapaneseAssets.preferredIndex([.missing,.missing]) == 0)
    precondition(JapaneseAssets.preferredIndex([.unsupported]) == nil)
    print("PASS Japanese recognition / prefer installed / reuse active download / supported fallback")
    try verifyJapaneseAssets()
    try verifyStereoSpeech()
    verifyReadingPosition()
    try verifyTourPractice()
    var segments = SpeechSegments()
    precondition(segments.update("変更前",final:false) == "変更前")
    precondition(segments.update("変更後の",final:true) == "変更後の")
    precondition(segments.update("3行目",final:false) == "変更後の3行目")
    precondition(segments.finalText == nil)
    precondition(segments.update("6行目だけ修正して",final:true) == "変更後の6行目だけ修正して")
    precondition(NumberedSelection.edit(segments.finalText ?? "")?.first == 6)
    print("PASS streaming Japanese segments / replace provisional / retain confirmed / no partial final")

    precondition(LocalSpeechStatus(recognizerExists:false,onDevice:true,available:true) == .missing)
    precondition(LocalSpeechStatus(recognizerExists:true,onDevice:false,available:true) == .unsupported)
    precondition(LocalSpeechStatus(recognizerExists:true,onDevice:true,available:false) == .unavailable)
    precondition(LocalSpeechStatus(recognizerExists:true,onDevice:true,available:true) == .ready)
    print("PASS local Japanese speech / recognizer missing / on-device unavailable / service offline / ready")
    for scheme in [ColorScheme.light,.dark] {
        let trial = Dictation()
        trial.transcript = "12行目から18行目を図で説明して"
        trial.complete("途中の文章",final:false)
        precondition(VoiceTrialPanel.operation(trial.result) == nil)
        trial.complete("文字起こしを確認してください。",final:true)
        precondition(VoiceTrialPanel.operation(trial.result) == .explainLines)
        let panel = VoiceTrialPanel(device:"DJI Mic 3 · 検証用",permissions:"マイク 許可済み　音声認識 許可済み",key:16,toggle:false,voice:trial,status:.ready,start:{fatalError()},stop:{fatalError()},close:{})
        let host = NSHostingView(rootView:panel.background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme))
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let image = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "trial-dark.png":"trial-light.png"))
        trial.cancel()
        let offline = VoiceTrialPanel(device:"テスト入力",permissions:"マイク 未確認　音声認識 未許可",key:16,toggle:false,voice:trial,available:false,status:.unsupported,denied:true,start:{fatalError()},stop:{fatalError()},close:{})
        let check = NSHostingView(rootView:offline.background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme))
        check.frame = NSRect(origin:.zero,size:check.fittingSize)
        check.layoutSubtreeIfNeeded()
        let bitmap = check.bitmapImageRepForCachingDisplay(in:check.bounds)!
        check.cacheDisplay(in:check.bounds,to:bitmap)
        try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "speech-dark.png":"speech-light.png"))
        precondition(trial.transcript.isEmpty && VoiceTrialPanel.operation(trial.result) == nil)
    }
    print("PASS local speech trial / ignore partial / classify final / clear / light and dark")
    for scheme in [ColorScheme.light,.dark] {
        let panel = VisualCommentSheet(title:"再生キューの動作",comment:.constant("最後の曲でも再生位置を残したい。"))
        let host = NSHostingView(rootView:panel.background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme))
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let image = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "comment-key-dark.png":"comment-key-light.png"))
    }
    for scheme in [ColorScheme.light,.dark] {
        let voice = Dictation()
        voice.transcript = "空のキューでは現在の曲を維持する。"
        voice.complete("文字起こし完了",final:true)
        let panel = BranchTranscript(purpose:.conclusion,original:"確認済み",speech:voice,
                                     cancel:{},apply:{_ in fatalError()})
        let host = NSHostingView(rootView:panel.background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme))
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let image = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "branch-key-dark.png":"branch-key-light.png"))
    }
    for scheme in [ColorScheme.light,.dark] {
        let panel = JevPayloadPreview(model:"jev-latest",text:"変更した範囲を見たい")
        let host = NSHostingView(rootView:panel.background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme))
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let image = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "jev-body-dark.png":"jev-body-light.png"))
    }
    for scheme in [ColorScheme.light,.dark] {
        let panel = EvaluationConfirmation(model:"jev-latest",state:"曲送りの図を確認",enabled:true,cancel:{},send:{_ in fatalError()},raw:true)
        let host = NSHostingView(rootView:panel.background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme))
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let image = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "eval-body-dark.png":"eval-body-light.png"))
    }
    verifySpeechDelivery()
    verifyCommandJump()
    verifyBranchRecordingKey()
    verifyCommitRecordingKey()
    verifyDelayedPermissions()
    try verifyMergeSourceView()
    for active in [true,false] {
        let monitor = UpdateMonitor()
        monitor.available = "v1.0.0"
        monitor.source = ReleaseSource("Example/Takt")
        monitor.status = "前回の確認で安定版 v1.0.0 が見つかりました。"
        let prefs = UserDefaults(suiteName:"fixture."+UUID().uuidString)!
        prefs.register(defaults:["updates.source":"Example/Takt","updates.daily":true])
        let view = UpdatePanel(monitor:monitor,activity:active ? "Codex が実行中":nil,suggested:active ? nil:ReleaseSource("Example/Stable")){fatalError("unexpected navigation")}
            .defaultAppStorage(prefs).frame(width:420).padding(16)
            .background(active ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,active ? .dark:.light)
        let host = NSHostingView(rootView:view)
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let image = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:active ? "update-active.png":"update-idle.png"))
    }
    let flow = Artifact.decode(#"{"schemaVersion":1,"type":"artifact","id":"skip","title":"最後の曲でスキップしたら？","format":"diagram","content":{"nodes":[{"id":"request","label":"スキップを押す"},{"id":"queue","label":"次の曲を取り出せる？","file":"Sources/Player.swift","line":6},{"id":"keep","label":"再生中の曲を維持"},{"id":"next","label":"次の曲を再生"}],"edges":[{"from":"request","to":"queue"},{"from":"queue","to":"keep","label":"キューが空"},{"from":"queue","to":"next","label":"次の曲あり"}]}}"#)!
    let step = DiagramStep(flow,focus:"")
    precondition(step.node.id == "queue")
    precondition(step.inputs.map(\.node.id) == ["request"] && step.outputs.map(\.node.id) == ["keep","next"])
    let quote = step.quote(flow,message:"a1")!.text
    precondition(quote.contains("Sources/Player.swift") && quote.contains("キューが空") && quote.contains("次の曲あり"))
    precondition(DiagramStep(flow,focus:"keep").outputs.isEmpty)
    let pointer = DiagramPointer(flow,message:"a1",focus:"queue")!
    precondition(pointer.resolve(("a2",flow)) == nil)
    let focused = pointer.resolve(("a1",flow))!
    let scope92 = ReferenceScope(session:"s",branch:"b",host:"machine",root:"/test")
    let references92 = RecentReferences()
    let voice92 = references92.capture(in:scope92,selection:focused,tray:ContextTray(),diagram:true)
    let moved = DiagramPointer(flow,message:"a1",focus:"keep")!
    precondition(moved.quote != focused && voice92.candidates("ここを説明して") == [focused])
    let terminal92 = ContextTray.Item(text:"terminal",pinned:false)
    let both92 = references92.capture(in:scope92,selection:focused,tray:ContextTray(),terminal:terminal92,diagram:true)
    precondition(both92.candidates("この分岐条件を説明して") == [focused])
    precondition(both92.candidates("このログを説明して") == [terminal92])
    precondition(both92.candidates("ここを説明して") == [focused,terminal92])
    var tray92 = ContextTray()
    tray92.add("unrelated")
    precondition(references92.capture(in:scope92,selection:nil,tray:tray92,diagram:true).candidates("ここを説明して") == [])
    precondition(references92.capture(in:scope92,selection:terminal92,tray:tray92).candidates("このノードを説明して") == [])
    print("PASS spoken diagram / captured focus / artifact version / terminal ambiguity / no stale fallback")
    for dark in [true,false] {
        let panel = DiagramFlow(item:flow,accent:dark ? Color(rgb:0x91a8ff):Color(rgb:0x385cbe),focus:.constant("queue"),
                                 visit:{_ in fatalError()},choose:{_ in fatalError()},message:"a1",cite:{_ in fatalError()})
            .padding(18).frame(width:dark ? 410:285).background(dark ? Color(rgb:0x22232c):Color.white)
            .environment(\.colorScheme,dark ? .dark:.light)
        let host = NSHostingView(rootView:panel)
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:dark ? "flow-dark.png":"flow-light.png"))
    }
    print("PASS diagram / predecessor and successors / branch labels / contextual quote")
    for scheme in [ColorScheme.light,.dark] {
        let sample = PiModel(["provider":"ollama-cloud","id":"deepseek-fixture"])!
        let diagnostic = Rex.piReport(startup:sample,models:scheme == .dark ? [sample]:[])
        let panel = HarnessPreferences(rex:Rex(),remote:scheme == .dark ? RemoteFolder(registration:"fixture",server:"server-a",label:"devbox",path:"/workspace/Takt"):nil,results:[.pi:"Rex と双方向通信を確認\n"+diagnostic]).padding(20).frame(width:scheme == .dark ? 450:360)
            .background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme)
        let host = NSHostingView(rootView:panel)
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "diagnose-dark.png":"diagnose-light.png"))
    }
    for scheme in [ColorScheme.light,.dark] {
        let panel = VoiceOperationTest().padding(20).frame(width:scheme == .dark ? 450:330)
            .background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme)
        let host = NSHostingView(rootView:panel)
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "voice-test-dark.png":"voice-test-light.png"))
    }
    for scheme in [ColorScheme.light,.dark] {
        let panel = RecordingKeyTest(key:13,toggle:scheme == .dark)
            .background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme)
        let host = NSHostingView(rootView:panel)
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "recording-key-dark.png":"recording-key-light.png"))
    }
    func request() -> EditReview {
        EditReview(root:URL(fileURLWithPath:FileManager.default.currentDirectoryPath),thread:"example",turn:"turn",item:"item",
                   changes:["Player.swift","PlayerTests.swift"].map{ path in
            ["path":path,"kind":["type":"add"],"diff":"@@ -0,0 +1,3 @@\n+func skip() {\n+    if let next = queue.pop() { current = next }\n+}"] as [String:Any]
        })!
    }
    let patchText = "@@ -2,2 +2,3 @@\n context\n-old\n+new\n+next\n"
    let compared = ReviewPatch.rows(patchText)
    precondition(compared.count == 4 && compared.last?.right?.number == 4)
    for invalid in [patchText+"extra", "metadata\n"+patchText,"@@ -1 +1 @@\n-old", "+raw"] {
        precondition(ReviewPatch.rows(invalid).isEmpty)
        precondition(String(ReviewPatch.colored(invalid,accent:.blue).characters) == invalid)
    }
    let change = request()
    var progress = ReviewProgress(change)
    progress.move(-1)
    precondition(progress.index == 0 && !progress.ready(change))
    progress.toggle()
    progress.move(1)
    progress.move(1)
    precondition(progress.index == 1 && !progress.ready(change))
    progress.toggle()
    precondition(progress.ready(change) && !progress.ready(request()))
    progress.move(-1)
    progress.toggle()
    precondition(!progress.ready(change))
    for scheme in [ColorScheme.light,.dark] {
        let panel = ReviewPanel(change:change,codeSize:scheme == .dark ? 13:17,split:scheme == .dark){_ in fatalError("automatic decision")}
            .frame(width:scheme == .dark ? 680:520,height:500)
            .background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme)
        let host = NSHostingView(rootView:panel)
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "review-dark.png":"review-light.png"))
    }
    print("PASS review / each file / revoke / request isolation / light and dark")
    let answer = "## キューの更新\n\n**次の曲**があるときだけ `current` を更新します。\n- 空なら再生中の曲を維持\n1. 最後の曲でスキップを確認\n```swift\nif let next = queue.pop() {\n    current = next\n}\n```"
    let parsed = ReplyBlock.parse(answer)
    precondition(parsed.count == 5 && parsed.first == .heading(2,"キューの更新"))
    precondition(parsed.last == .code("swift","if let next = queue.pop() {\n    current = next\n}"))
    for invalid in ["```swift\nunfinished","```takt-artifact\n{}\n```"] {
        precondition(ReplyBlock.parse(VisualReply(invalid).text) == [.literal(invalid)])
    }
    for scheme in [ColorScheme.light,.dark] {
        let panel = VisualAnswer(reply:VisualReply(answer),size:14,codeSize:13,accent:.blue){_ in fatalError()}
            .padding(18).frame(width:scheme == .dark ? 420:260)
            .background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme)
        let host = NSHostingView(rootView:panel)
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "answer-dark.png":"answer-light.png"))
    }
    print("PASS Agent answer / Markdown / literal fallback")
    try verifyLongDiff()
    let previous = PiModel(["provider":"ollama-cloud","id":"deepseek-fixture"])!
    var picker = PiPickerState(previous)
    precondition(picker.ready && picker.selectedModel == previous)
    picker.replaceCatalog([])
    precondition(picker.models.isEmpty && picker.unlisted == previous && picker.selectedModel == previous)
    let direct = PiModel(["provider":"deepseek","id":"chat"])!
    let sameName = PiModel(["provider":"deepseek","id":previous.id])!
    let changedRoute = PiHistoryRoute(resuming:true,previous:previous,selected:sameName)!
    precondition(PiHistoryRoute(resuming:false,previous:previous,selected:sameName) == nil)
    precondition(PiHistoryRoute(resuming:true,previous:previous,selected:previous) == nil)
    precondition(PiHistoryRoute(resuming:true,previous:nil,selected:nil) != nil)
    precondition(PiHistoryRoute(resuming:true,previous:previous,selected:nil) != nil)
    precondition(PiHistoryRoute(resuming:true,previous:previous,selected:direct) != changedRoute)
    print("PASS Pi history / same ID different provider / unpinned defaults / explicit same route")
    picker.replaceCatalog([direct])
    precondition(picker.models == [direct] && picker.unlisted == previous)
    precondition(Rex.providerCounts(picker.models) == "ollama-cloud · 0 件　deepseek · 1 件")
    precondition(picker.neighbor(1) == direct && picker.neighbor(-1) == direct)
    picker.replaceCatalog([previous,direct])
    precondition(picker.neighbor(1) == direct && picker.neighbor(-1) == nil)
    picker.model = direct
    precondition(picker.neighbor(-1) == previous && picker.neighbor(1) == nil)
    picker.checking = true
    precondition(picker.neighbor(-1) == nil)
    picker.checking = false
    picker.model = previous
    print("PASS Pi model navigation / missing current / boundaries / inspection lock")
    precondition(picker.unlisted == nil && picker.selectedModel == previous)
    picker.replaceCatalog(nil)
    precondition(picker.catalog == nil && picker.selectedModel == previous)
    print("PASS Pi picker / empty and refreshed catalog / previous outside provider counts")
    picker.checking = true
    precondition(!picker.ready)
    picker.checking = false
    picker.manual = true
    picker.identifier = ""
    precondition(!picker.ready)
    picker.identifier = "second"
    precondition(picker.ready && picker.selectedModel?.id == "second")
    picker.manual = false
    precondition(picker.selectedModel == previous)
    for scheme in [ColorScheme.light,.dark] {
        picker = PiPickerState(nil)
        picker.record(PiInspection(model:previous,listed:scheme == .light))
        precondition(picker.selectedModel == nil)
        var chosen = picker
        chosen.chooseInspected()
        precondition(chosen.selectedModel == (scheme == .light ? previous:nil))
        precondition(chosen.inspected == nil && chosen.notice.isEmpty)
        chosen.model = nil
        precondition(chosen.selectedModel == nil && chosen.inspected == nil)
        var invalidated = picker
        invalidated.clearInspection()
        invalidated.chooseInspected()
        precondition(invalidated.selectedModel == nil)
        picker = PiPickerState(previous)
        picker.model = sameName
        picker.replaceCatalog(scheme == .light ? [sameName,previous]:[])
        let panel = VStack(alignment:.leading,spacing:12) {
            PiHistoryNotice(route:changedRoute,approved:.constant(nil))
            PiModelPicker(state:.constant(picker),inspect:{_ in fatalError("automatic inspection")}){fatalError("automatic model query")}
        }.padding(22).frame(width:470).background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme)
        let host = NSHostingView(rootView:panel)
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "pi-dark.png":"pi-light.png"))
    }
    print("PASS Pi picker / manual validation / previous selection / explicit inspected model / unavailable and stale refusal")
    for initial in ["8",nil] {
        var edge:CGFloat?
        var saves = 0
        let scroll = ConversationScroll(initial:initial,latest:"30",save:{_ in saves += 1}) {
            LazyVStack {
                ForEach(1...30,id:\.self){ i in
                    Text("会話の発言 "+String(i)).frame(height:38)
                        .onGeometryChange(for:CGFloat.self) { geometry in
                            let rect = geometry.frame(in:.named("testViewport"))
                            return initial == nil ? rect.maxY:rect.minY
                        } action: { y in
                            if i == (initial == nil ? 30:8) {edge = y}
                        }.id(String(i))
                }
            }.scrollTargetLayout()
        }.coordinateSpace(name:"testViewport").frame(width:330).background(Color.white).environment(\.colorScheme,.light)
        let host = NSHostingView(rootView:scroll)
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:330,height:240),styleMask:.borderless,backing:.buffered,defer:false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.2))
        for height in [240,175,280,240] {
            window.setContentSize(NSSize(width:330,height:height))
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.12))
            let expected = initial == nil ? CGFloat(height):0
            precondition(abs((edge ?? -1000)-expected) < 3 && saves == 0,"scroll edge "+String(describing:edge)+" expected "+String(describing:expected))
        }
        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:("scroll-"+(initial ?? "bottom"))+".png"))
    }
    print("PASS conversation resize / latest visible / saved message anchored / no position writes")
    for scheme in [ColorScheme.light,.dark] {
        let stack = VStack(spacing:10) {
            ForEach(Pulse.labels.indices,id:\.self) { phase in
                HStack {
                    Text(Pulse.labels[phase]).frame(width:125,alignment:.leading)
                    Pulse(accent:scheme == .dark ? Color(rgb:0x91acff):Color(rgb:0x305dd3),feedback:.example(phase),stationary:true)
                }
            }
        }.padding(16).frame(width:480).background(scheme == .dark ? Color(rgb:0x242635):Color.white)
        let host = NSHostingView(rootView:stack.environment(\.colorScheme,scheme))
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "voice-dark.png":"voice-light.png"))
    }
    let steerDB = Notebook(url:URL(fileURLWithPath:"steer.sqlite"))
    let thread = try steerDB.history("/Demo")
    let ledger = RunLedger(url:steerDB.url,id:UUID().uuidString)
    _ = try steerDB.history("/Demo",.begin(thread.current!,ledger.id,"fixture",.codex,"fixture",false))
    try ledger.enqueue("境界条件のテストも追加してください。",agent:.codex)
    let bar = InstructionBar(ledger:ledger,agent:.codex,destination:"Demo",draft:.constant(""),locked:false)
    let fixture = NSHostingView(rootView:bar.padding().frame(width:336).background(Color(rgb:0x292b36)).environment(\.colorScheme,.dark))
    fixture.frame = NSRect(origin:.zero,size:fixture.fittingSize)
    fixture.layoutSubtreeIfNeeded()
    let receipt = fixture.bitmapImageRepForCachingDisplay(in:fixture.bounds)!
    fixture.cacheDisplay(in:fixture.bounds,to:receipt)
    try receipt.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"instruction.png"))
    for scheme in [ColorScheme.light,.dark] {
        let message = InstructionMessage(text:"空のキューのテストも追加してください。",accent:scheme == .dark ? Color(rgb:0x91acff):Color(rgb:0x305dd3),size:13)
        let host = NSHostingView(rootView:message.padding().frame(width:scheme == .dark ? 370:280).background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme))
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "message-dark.png":"message-light.png"))
    }
    for scheme in [ColorScheme.light,.dark] {
        let report = Rex.piReport(startup:previous,models:scheme == .dark ? []:[previous,direct])
        let row = SetupAgentRow(agent:.pi,missing:false,report:"Rex と双方向通信を確認\n"+report,check:{})
        let view = NSHostingView(rootView:row.padding().frame(width:scheme == .dark ? 436:340)
            .background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme))
        view.frame = NSRect(origin:.zero,size:view.fittingSize)
        view.layoutSubtreeIfNeeded()
        let capture = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
        view.cacheDisplay(in:view.bounds,to:capture)
        try capture.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "setup-pi-dark.png":"setup-pi-light.png"))
        let remote = RexHost(id:"fixture",label:"devbox")
        let options = ["terminal-a","terminal-b"].map {Snapshot(host:"test",sessions:[Session(session_id:"s",label:"開発")],session:"s",block:$0,remoteCount:0)}
        let message = SetupMachines(terminals:.constant(LocalTerminalChoices(options:options,block:scheme == .dark ? "terminal-b":nil)),hosts:[remote],diagnoses:[remote:scheme == .dark ? .ssh:.reachable],check:{_ in},reopen:{},select:{_ in})
        let host = NSHostingView(rootView:message.padding().frame(width:scheme == .dark ? 436:340).background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme))
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "setup-dark.png":"setup-light.png"))
    }
    for scheme in [ColorScheme.light,.dark] {
        let choice = ReferenceChoice(scope:.init(session:"s",branch:"b",host:"h",root:"/project"),
            items:[.init(text:"Player.swift [Diff 表示 6–8 行目]\n+ guard let next = queue.pop() else { return }",pinned:false),
                   .init(text:"Queue.swift [コード 4 行目]\nvar current: Track?",pinned:false)])
        let spoken = OperationRequest.spokenTarget("二番",in:choice.options)
        precondition(spoken == "1" && choice.selected([spoken!])?.text == choice.items[1].text)
        precondition(choice.selected(["0","1"]) == nil && choice.selected(["2"]) == nil)
        precondition(SpokenTargetPicker.nextNumber(count:2,current:nil,step:1) == 1)
        precondition(SpokenTargetPicker.nextNumber(count:2,current:nil,step:-1) == 2)
        precondition(SpokenTargetPicker.nextNumber(count:2,current:2,step:1) == 2)
        let message = ReferencePicker(choice:choice){_ in}
        let host = NSHostingView(rootView:message.background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme))
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "references-dark.png":"references-light.png"))
    }
    for scheme in [ColorScheme.light,.dark] {
        let excerpt = MessageExcerpt(Message(id:"fixture",body:"キューが空の場合は再生中の曲を維持します。次の曲があるときだけ、再生位置を更新するように変更しました。\n最後の曲でスキップした場合のテストも追加しました。",origin:"main",role:"Codex"))
        let stopped = RunRecord(id:"fixture",agent:"Pi",started:"",outcome:"cancelled",draft:excerpt.text,editing:false)
        let message = MessageQuotePanel(excerpt:scheme == .dark ? MessageExcerpt(question:"q",run:stopped)!:excerpt,
                                        size:14,accent:.indigo,fork:scheme == .dark ? {_ in }:nil){_ in}
        let host = NSHostingView(rootView:message.background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme))
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "quote-dark.png":"quote-light.png"))
    }
    let mergeParent = ThreadNode(id:"main",title:"曲送りの修正",parent:"",head:"1",fork:"")
    let child = ThreadNode(id:"child",title:"空のキューの挙動",parent:"main",head:"2",fork:"1")
    let merge = MergePanel(source:child,target:mergeParent,messages:[
        Message(id:"first",body:"再生中の曲を残します。",origin:"child",role:"Pi"),
        Message(id:"2",body:"次の曲がない場合は、現在の曲を維持します。",origin:"child",role:"Codex")
    ],lastMergedHead:"first"){_ in}
    for scheme in [ColorScheme.dark,.light] {
        let mergeHost = NSHostingView(rootView:merge.background(scheme == .dark ? Color(rgb:0x22232c) : Color.white).environment(\.colorScheme,scheme))
        mergeHost.frame = NSRect(origin:.zero,size:mergeHost.fittingSize)
        mergeHost.layoutSubtreeIfNeeded()
        let mergeImage = mergeHost.bitmapImageRepForCachingDisplay(in:mergeHost.bounds)!
        mergeHost.cacheDisplay(in:mergeHost.bounds,to:mergeImage)
        try mergeImage.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "merge.png" : "merge-light.png"))
    }
    let changes = [GitChange(path:"Sources/Player.swift",status:"MM"),GitChange(path:"Tests/Queue.swift",status:"??"),GitChange(path:"Sources/Legacy.swift",status:"D ")]
    var paths = FileReferences()
    try paths.toggle("Sources/Legacy.swift")
    try paths.toggle("Tests/日本語 file.swift")
    for scheme in [ColorScheme.light,.dark] {
        let panel = FileReferencePanel(files:.constant(paths),load:{_,_ in []}){_ in}
        let host = NSHostingView(rootView:panel.background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme))
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "paths-dark.png":"paths-light.png"))
    }
    for mode in [FileQuoteMode.code,.diff] {
        var requests = [FileQuoteMode]()
        var visible = [ContextTray.Item]()
        var panel = FileReferencePanel(files:.constant(paths),initialMode:mode,load:{files,requested in
            requests.append(requested)
            return files.paths.map{path in
                let content = requested == .diff ? "-let count = 0\n+let count = 1" : "let count = 1"
                return ContextTray.Item(text:path+" ["+requested.rawValue+"]\n"+content,pinned:false)
            }
        },apply:{_ in fatalError("unconfirmed voice attachment")})
        panel.displayed = {visible = $0}
        let host = NSHostingView(rootView:panel.background(Color(rgb:0x22232c)).environment(\.colorScheme,.dark))
        let window = NSWindow(contentRect:NSRect(origin:.zero,size:host.fittingSize),styleMask:.borderless,backing:.buffered,defer:false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.35))
        precondition(visible.count == 2 && visible.allSatisfy{$0.text.contains(mode.rawValue)},"preview disappeared")
        precondition(requests == [mode],"wrong or repeated preview")
        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:mode == .code ? "voice-code.png":"voice-diff.png"))
        print("PASS spoken preview / "+mode.rawValue+" / one read / no auto-attach")
    }
    let list = ChangeList(files:changes,selected:"Sources/Legacy.swift",accent:Color(rgb:0x91a8ff),message:"",picking:paths){_ in}
    let changeView = NSHostingView(rootView:list.padding(8).frame(width:190,height:175).background(Color(rgb:0x22232c)).environment(\.colorScheme,.dark))
    changeView.frame = NSRect(x:0,y:0,width:190,height:175)
    changeView.layoutSubtreeIfNeeded()
    let changeImage = changeView.bitmapImageRepForCachingDisplay(in:changeView.bounds)!
    changeView.cacheDisplay(in:changeView.bounds,to:changeImage)
    try changeImage.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"changes.png"))
    var tray = ContextTray()
    tray.add("Player.swift [Diff HEAD 12 行目]\nold",pinned:true)
    tray.add("Player.swift [Diff 作業ツリー 12–13 行目]\nnew")
    tray.add("Terminal · swift test\n8 passed")
    precondition(TaktIntent.local("引用一覧を開いて") == .showReferences)
    for scheme in [ColorScheme.light,.dark] {
        let bar = ContextSummary(tray:tray,accent:.indigo){fatalError("unexpected action")}
        let view = NSHostingView(rootView:bar.padding(8).frame(width:280)
            .background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme))
        view.frame = NSRect(origin:.zero,size:view.fittingSize)
        precondition(view.frame.height <= 54)
        view.layoutSubtreeIfNeeded()
        let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
        view.cacheDisplay(in:view.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "summary-dark.png":"summary-light.png"))
    }
    print("PASS compact citation summary / narrow / light and dark / spoken command")
    var edited = tray
    let focus = edited.items[1].text
    precondition(edited.selectedIndex(nil) == 2 && edited.selectedIndex(focus) == 1)
    edited.apply(.remove(0))
    precondition(edited.selectedIndex(focus) == 0)
    edited.apply(.pin(edited.selectedIndex(focus)!))
    precondition(edited.items[0].pinned && edited.selectedIndex(focus) == 0)
    edited.apply(.remove(0))
    precondition(edited.selectedIndex(focus) == 0)
    edited.apply(.clearTemporary)
    precondition(edited.selectedIndex(focus) == nil)
    print("PASS citation cursor / pin / previous row removed / fallback / empty")
    let newSource = QuoteSource(path:"A.swift",diff:false,content:"new",selectedLines:[1])
    let newItem = ContextTray.Item(text:"new",pinned:false,source:newSource)
    for variant in ["ambiguous","different","diff","duplicate","current"] {
        var check = ContextTray()
        check.add("old",pinned:true,source:QuoteSource(path:variant == "different" ? "B.swift":"A.swift",diff:variant == "diff",content:variant == "current" ? "new":"old"))
        if variant == "ambiguous" {check.add("other",source:check.items.first?.source)}
        if variant == "duplicate" {check.add("new",source:newSource)}
        let saved = check
        do {try check.replaceOutdated(with:newItem);fatalError("unexpected replacement")} catch is Failure {}
        precondition(check == saved)
    }
    print("PASS stale quote replacement / ambiguous / different file / mode / duplicate / current")
    let strip = ContextStrip(tray:tray,accent:Color(rgb:0x91a8ff)){_ in}
    let stripView = NSHostingView(rootView:strip.padding(12).frame(width:355).background(Color(rgb:0x22232c)).environment(\.colorScheme,.dark))
    stripView.frame = NSRect(origin:.zero,size:stripView.fittingSize)
    stripView.layoutSubtreeIfNeeded()
    let stripImage = stripView.bitmapImageRepForCachingDisplay(in:stripView.bounds)!
    stripView.cacheDisplay(in:stripView.bounds,to:stripImage)
    try stripImage.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"context.png"))
    for (scheme,width) in [(ColorScheme.dark,360.0),(.light,300.0)] {
        let detail = ContextStrip(tray:tray,accent:.blue,apply:{_ in fatalError("unexpected quote edit")},showingDetail:true,chosen:tray.items[scheme == .dark ? 0:1].text)
        let host = NSHostingView(rootView:detail.padding(12).frame(width:width).background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme))
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let image = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "detail-dark.png":"detail-light.png"))
    }
    for count in [1,2,3,5,9] {
        var quotes = ContextTray()
        for i in 1...count {quotes.add("引用 "+String(i)+"\n"+String(repeating:"本文\n",count:50))}
        for width:CGFloat in [300,360] {
            let sizes = [false,true].map { detail in
                let strip = ContextStrip(tray:quotes,accent:.blue,apply:{_ in},showingDetail:detail)
                return NSHostingView(rootView:strip.padding(12).frame(width:width)).fittingSize
            }
            precondition(sizes[0] == sizes[1] && sizes[0].width == width && sizes[0].height <= 260)
        }
    }
    print("PASS citation popover / stable size across list and detail / 1 through 9 items")
    let patch = "@@ -11,3 +11,4 @@\n func play() {\n-    current = queue.pop()\n+    guard let next = queue.pop() else { return }\n+    current = next\n }"
    let split = Comparison(rows:PatchRow.parse(patch),size:13,accent:.indigo,path:"Player.swift",cite:{_ in},selection:.constant(PatchSelection(right:true,anchor:2,end:3)))
    for size in [12.0,19.0] {
        let reader = SourceReader(text:patch,diff:true,size:size,accent:.indigo,selection:.constant(nil))
        let host = NSHostingView(rootView:reader.frame(width:400,height:220))
        host.frame = NSRect(x:0,y:0,width:400,height:220)
        host.layoutSubtreeIfNeeded()
        func textView(_ view:NSView)->NSTextView? {
            if let text = view as? NSTextView {return text}
            for child in view.subviews {
                if let text = textView(child) {return text}
            }
            return nil
        }
        let font = textView(host)?.textStorage?.attribute(.font,at:0,effectiveRange:nil) as? NSFont
        precondition(font?.pointSize == CGFloat(size),"Diff reader should honor configured text size")
    }
    print("PASS Diff reader / AppKit text storage / 12 and 19 pt")
    let source = SourceReader(text:patch,diff:true,size:14,accent:.indigo,selection:.constant(nil))
    for (name,width,view) in [("split",800,AnyView(split)),("source",440,AnyView(source))] {
        let host = NSHostingView(rootView:view.frame(width:CGFloat(width),height:270).background(Color.white).environment(\.colorScheme,.light))
        host.frame = NSRect(x:0,y:0,width:width,height:270)
        host.layoutSubtreeIfNeeded()
        let image = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:name+".png"))
    }
    for (name,width,scheme) in [("scope",440,ColorScheme.dark),("scope-narrow",320,ColorScheme.light)] {
        let scope = EditScope([QuoteSource(path:"Sources/Player.swift",diff:false,content:"",selectedLines:[2,3,4,8])])
        let view = EditScopeView(scope:scope).padding().frame(width:CGFloat(width),height:116)
            .background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme)
        let host = NSHostingView(rootView:view)
        host.frame = NSRect(x:0,y:0,width:width,height:116)
        host.layoutSubtreeIfNeeded()
        let image = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:name+".png"))
    }
    let tryPreview = try String(contentsOfFile:"preview.json",encoding:.utf8)
    precondition(VisualSkill.load(from:nil) == nil)
    precondition(VisualSkill.load(from:URL(fileURLWithPath:".")) == nil)
    for editing in [true,false] {
        let warnings = (1...9).map { i in
            SourceWarning(source:QuoteSource(path:"Sources/Player"+String(i)+".swift",diff:i%2 == 0,content:""),readable:i != 3)
        }
        let sheet = ChangedSources(warnings:warnings,revisit:{_ in fatalError("auto read")},editing:editing,back:{fatalError("auto cancel")},useSnapshot:{fatalError("auto send")})
        let host = NSHostingView(rootView:sheet.background(editing ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,editing ? .dark:.light))
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let image = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:editing ? "changed-edit.png":"changed-read.png"))
    }
    precondition(ConfirmQuestion.height(for:650) == 530)
    for (name,preset,scheme) in [("confirm-remote-pi",RequestPreset.selectedEdit,ColorScheme.light),("confirm-selected",RequestPreset.selectedEdit,ColorScheme.dark),("confirm-unresolved",.unresolvedEdit,.light),("confirm-unresolved-pi",.unresolvedEdit,.dark),("confirm-visual",.visual,ColorScheme.light),("confirm-visual-pi",.visual,ColorScheme.dark),("confirm-answer-pi",.previousVisual,ColorScheme.light),("confirm-answer",.previousVisual,ColorScheme.dark),("confirm-fork",.forkVisual,ColorScheme.light),("confirm-merge",.mergePlan,ColorScheme.dark)] {
        let remote = name.hasSuffix("-pi") ? RemoteFolder(registration:"fixture",server:"server-a",label:"devbox",path:"/Example") : nil
        var question = Question(agent:remote == nil ? .codex : .pi,root:URL(fileURLWithPath:"/Example"),branch:preset == .forkVisual ? child : mergeParent,session:"s",remote:remote,
                                text:preset == .mergePlan ? "合流した案を実装して" : preset == .forkVisual ? "分岐元を図にして" : preset == .visual ? "図にして" : preset == .previousVisual ? "直前の回答を図にして" : "ここだけ修正",context:"earlier-only")
        if preset == .unresolvedEdit {
            var ambiguous = question
            ambiguous.sources = [QuoteSource(path:"Sources/Player.swift",diff:false,content:"file")]
            ambiguous.preset = RequestPreset.resolve(draft:"１ ２行目だけ修正して",sources:ambiguous.sources,canEdit:true)
            precondition(!ambiguous.canEdit && ambiguous.prompt(.none,visual:false,editing:true) == nil)
        }
        if preset == .selectedEdit {
            question.sources = [QuoteSource(path:"Sources/Player.swift",diff:true,content:"",selectedLines:[7,8])]
        }
        let last = Message(id:"answer",body:"次の曲があれば再生位置を更新し、キューが空なら現在の曲を維持します。",origin:"main",role:"Pi")
        question.previousAnswer = History(messages:[last]).previousAnswer
        question.composition = ComposerDraft(text:question.text,tray:ContextTray())
        question.preset = preset
        if preset == .visual || preset == .previousVisual {precondition(question.offersPreviousDiagram)}
        let followup = question.prompt(.previous,visual:true,editing:false)!
        let attachment = question.attachment(.previous)!
        precondition(followup.hasSuffix(attachment+"質問\n"+question.text))
        precondition(attachment.contains(last.body) && !attachment.contains("takt-artifact"))
        precondition(question.attachment(.none) == "")
        precondition(followup.contains(last.body) && !followup.contains("earlier-only"))
        precondition(question.prompt(.recent,visual:false,editing:false)!.contains("earlier-only"))
        precondition(!question.prompt(.none,visual:false,editing:false)!.contains(last.body))
        if preset == .forkVisual {
            question.forkContext = "user · 最後の曲でスキップしたら？\n\nCodex · キューが空なら再生を続けます。"
            let only = question.prompt(.fork,visual:true,editing:false)!
            precondition(only.contains(question.forkContext!) && !only.contains("earlier-only") && !only.contains(last.body))
        } else {precondition(question.prompt(.fork,visual:false,editing:false) == nil)}
        if preset == .mergePlan {
            question.previousAnswer = nil
            question.previousMerge = "キューが空のときは現在の曲を維持し、次の曲があるときだけ切り替える。"
            let only = question.prompt(.merge,visual:false,editing:false)!
            precondition(only.contains(question.previousMerge!) && !only.contains("earlier-only") && !only.contains(last.body))
            question.mergeLabel = "この枝の最新の合流"
            precondition(question.prompt(.merge,visual:false,editing:false) == only.replacingOccurrences(of:"直前の合流",with:question.mergeLabel))
            question.mergeLabel = "直前の合流"
            precondition(!only.contains("apply_patch") && !only.contains("takt-artifact"))
            precondition(!question.prompt(.none,visual:false,editing:false)!.contains(question.previousMerge!))
        } else {precondition(question.prompt(.merge,visual:false,editing:false) == nil)}
        question.preset = preset
        if preset == .unresolvedEdit {
            precondition(!question.canEdit && question.prompt(.none,visual:false,editing:true) == nil)
            question.sources = [QuoteSource(path:"Player.swift",diff:false,content:"")]
            precondition(!question.canEdit && question.prompt(.none,visual:false,editing:true) == nil)
        }
        let prompt = question.prompt(.none,visual:true,editing:false)!
        precondition(prompt.contains("references/schema.json") && prompt.contains("name: takt-artifact"))
        precondition(prompt.contains(tryPreview) && prompt.hasSuffix(question.text))
        precondition(question.prompt(.none,visual:false,editing:false)?.contains("name: takt-artifact") == false)
        let panel = ConfirmQuestion(question:question,rex:Rex()){_,_,_,_,_ in fatalError("unexpected send")}
        let host = NSHostingView(rootView:panel.background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme))
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        precondition(host.frame.height <= 620 && host.frame.width == 490)
        host.layoutSubtreeIfNeeded()
        let image = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:name+".png"))
    }
    print("PASS visual Skill / bundled schema and preview / incomplete resources / opt out")
    for (name,width,scheme) in [("folders",420,ColorScheme.dark),("folders-small",300,ColorScheme.light)] {
        let view = DirectoryChoices(names:["Audio Lab","Sources","画面デザイン"]){_ in}
            .padding().frame(width:CGFloat(width),height:160)
            .background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme)
        let host = NSHostingView(rootView:view)
        host.frame = NSRect(x:0,y:0,width:width,height:160)
        host.layoutSubtreeIfNeeded()
        let image = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:name+".png"))
    }
    var log = ExecutionLog()
    log.codex("thread/tokenUsage/updated",["tokenUsage":["last":["totalTokens":12345]]])
    log.codex("item/completed",["item":["type":"commandExecution","id":"example","command":"swift test","status":"completed","exitCode":0,"durationMs":364,"aggregatedOutput":"Test Suite 'Example' passed.\nExecuted 8 tests, 0 failures."]])
    let terminalSnapshot = Snapshot(host:"local",sessions:[],session:"s",block:"b",remoteCount:0)
    let terminalRex = Rex { args in
        switch args {
        case ["api","call","server.status"]:return Data(#"{"host_id":"local"}"#.utf8)
        case ["block","ls","-s","s","--json"]:return Data(#"{"blocks":[{"block_id":"b","window_id":"tab","host_id":"local","creator_name":"com.superlogical.terminal"}]}"#.utf8)
        case ["session","inspect","s","--json"]:return Data(#"{"session_id":"s","label":"開発","windows":[{"window_id":"tab","label":"Takt"}]}"#.utf8)
        case ["client","ls","--json"]:return Data(#"{"clients":[{"client_id":"fixture-01","info":{"kind":"app","name":"Rex","platform":"macos","label":"MacBook Air"},"connection_state":"connected","session_ids":["s"]}]}"#.utf8)
        default:fatalError("unexpected action")
        }
    }
    for scheme in [ColorScheme.dark,.light] {
        let chooser = TerminalChooser(rex:terminalRex,snapshot:terminalSnapshot,folder:nil)
        let host = NSHostingView(rootView:chooser.background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme))
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.15))
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "route-dark.png":"route-light.png"))
    }
    log.codex("item/started",["item":["type":"commandExecution","id":"long","command":"swift test","status":"inProgress"]])
    log.codex("item/completed",["item":["type":"commandExecution","id":"failure","command":"swift build","status":"completed","exitCode":2,"aggregatedOutput":"Build failed: missing Example.swift"]])
    var past = RunRecord(id:"1",agent:"Codex",started:"2026-12-30 10:00:00",outcome:"completed",draft:"",editing:false)
    past.commands = [.init(status:.failed,exit:2,duration:450),.init(status:.unknown,exit:nil,duration:nil),.init(status:.success,exit:0,duration:810)]
    for scheme in [ColorScheme.light,.dark] {
        let panel = TerminalHistory(records:[past],reveal:{_ in fatalError("unexpected navigation")}).background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme)
        let host = NSHostingView(rootView:panel)
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "terminal-history-dark.png":"terminal-history-light.png"))
    }
    let terminal = TerminalPanel(log:log,size:13,accent:.indigo,active:true,connection:terminalSnapshot,rex:terminalRex,records:[past],pinned:.constant("failure"),cite:{_ in})
    let terminalView = NSHostingView(rootView:terminal.frame(width:355,height:165).background(Color(rgb:0x22232c)).environment(\.colorScheme,.dark))
    terminalView.frame = NSRect(x:0,y:0,width:355,height:165)
    terminalView.layoutSubtreeIfNeeded()
    let terminalImage = terminalView.bitmapImageRepForCachingDisplay(in:terminalView.bounds)!
    terminalView.cacheDisplay(in:terminalView.bounds,to:terminalImage)
    try terminalImage.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"terminal.png"))
    let preview = Artifact.decode(try String(contentsOfFile:"preview.json",encoding:.utf8))!
    var references = ContextTray()
    references.add("選んだ範囲",preview:PreviewReference(message:"original",artifact:preview.id,radius:25,tint:.rose))
    let sourceBody = "余分な説明\n```takt-artifact\n"+(try preview.visualJSON())+"\n```"
    let notes = [Message(id:"original",body:sourceBody,origin:mergeParent.id,role:"Pi")]
    for agent in [Harness.pi,.codex] {
        let composed = ComposerDraft(text:"この範囲を直して",tray:references)
        var q = Question(agent:agent,root:URL(fileURLWithPath:"/Example"),branch:mergeParent,session:"s",remote:nil,text:composed.message,context:"other-history")
        q.composition = ComposerDraft(text:"異なる依頼",tray:references)
        precondition(q.reviewDraft.text == q.text && q.reviewDraft.tray.items.isEmpty)
        q.composition = composed
        precondition(q.reviewDraft.text == "この範囲を直して" && q.reviewDraft.tray == references)
        q.preparePreview(tray:references,draft:"この範囲を直して。",messages:notes)
        precondition(q.includePreview == (agent == .pi))
        let prompt = q.prompt(.preview,visual:true,editing:false)!
        precondition(prompt.contains("#E45E85") && prompt.contains("previewRadius") && !prompt.contains("余分な説明") && !prompt.contains("other-history"))
        precondition(q.prompt(.none,visual:false,editing:false) == "質問\n"+q.text)
        if agent == .pi {
            for (name,page,scheme) in [("quotes",OutgoingReview.Page.quotes,ColorScheme.light),("full",.full,.dark),("history",.history,.light)] {
                let review = OutgoingReview(draft:q.reviewDraft,outgoing:prompt,attachment:q.attachment(.preview),page:page)
                let host = NSHostingView(rootView:review.padding(10).frame(width:380,height:160).background(scheme == .light ? Color.white:Color(rgb:0x22232c)).environment(\.colorScheme,scheme))
                host.frame = NSRect(origin:.zero,size:host.fittingSize)
                host.layoutSubtreeIfNeeded()
                let image = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
                host.cacheDisplay(in:host.bounds,to:image)
                try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"review-"+name+".png"))
            }
        }
        let confirmation = ConfirmQuestion(question:q,rex:Rex()){_,_,_,_,_ in fatalError("unexpected send")}
        let host = NSHostingView(rootView:confirmation.background(Color(rgb:0x22232c)).environment(\.colorScheme,.dark))
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let image = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"preview-confirm-"+agent.rawValue+".png"))
        q.preparePreview(tray:references,draft:"この範囲を説明して",messages:notes)
        precondition(!q.includePreview)
    }
    print("PASS preview request / matching author / explicit revision / opt out / no hidden history")
    try verifyVisualDraft(preview)
    try verifyOfflineWindow(preview)
    let graph = VisualReply(try String(contentsOfFile:"SKILL.md",encoding:.utf8)).items[0]
    for scheme in [ColorScheme.light,.dark] {
        let color = scheme == .dark ? Color(rgb:0x91a8ff):Color.indigo
        let area = PreviewRegion(CGPoint(x:14,y:82),CGPoint(x:255,y:140),size:CGSize(width:270,height:160))!
        let canvas = PreviewCanvas(item:preview,accent:color,radius:14,message:nil,cite:nil)
            .overlay{RegionHighlight(region:area,accent:color)}
            .padding().frame(width:scheme == .dark ? 340:305)
            .background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme)
        let host = NSHostingView(rootView:canvas)
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "region-dark.png":"region-light.png"))
    }
    let historyText = "```takt-artifact\n"+(try preview.visualJSON())+"\n```"
    let timeline = VisualHistory(messages:["Codex","Pi","Codex"].enumerated().map{index,agent in
        Message(id:String(index),body:historyText,origin:"main",role:agent)
    },page:3)
    precondition(timeline.entries.count == 3)
    for dark in [true,false] {
        let panel = VStack {
            VisualHistoryBar(history:timeline,current:timeline.entries[1].id){_ in}
            VisualPanel(item:preview,accent:.indigo,visit:{_ in},feedback:{_,_ in})
        }.padding(.vertical,12).frame(width:dark ? 320:440,height:450)
            .background(dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,dark ? .dark:.light)
        let host = NSHostingView(rootView:panel)
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:dark ? "history-dark.png":"history-light.png"))
    }
    let tinted = VisualVersion.Draft(comment:"",radius:22,tint:.mint).applying(to:preview)
    let narrow = VisualPanel(item:tinted,accent:.indigo,visit:{_ in fatalError()},feedback:{_,_ in fatalError()})
    let palette = NSHostingView(rootView:narrow.frame(width:285,height:510).background(Color.white).environment(\.colorScheme,.light))
    palette.frame = NSRect(x:0,y:0,width:285,height:510)
    palette.layoutSubtreeIfNeeded()
    let paletteImage = palette.bitmapImageRepForCachingDisplay(in:palette.bounds)!
    palette.cacheDisplay(in:palette.bounds,to:paletteImage)
    try paletteImage.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"palette.png"))
    let linkedDiagram = Artifact.decode(#"{"schemaVersion":1,"type":"artifact","id":"flow","title":"曲送り","format":"diagram","content":{"nodes":[{"id":"a","label":"次の曲を確認","file":"Sources/Player.swift","line":2,"endLine":3}],"edges":[]},"actions":[{"kind":"openFile","target":"a","label":"実装を読む"},{"kind":"highlight","target":"a","label":"境界条件を見る"},{"kind":"presentDiff","target":"a","label":"変更を確認"}]}"#)!
    for item in [preview,graph,linkedDiagram] {
        let panel = VisualPanel(item:item,accent:Color(rgb:0x91a8ff),visit:{_ in fatalError("automatic navigation")},feedback:{_,_ in})
        let host = NSHostingView(rootView:panel.frame(width:350,height:430).background(Color(rgb:0x22232c)).environment(\.colorScheme,.dark))
        host.frame = NSRect(x:0,y:0,width:350,height:430)
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:(item.actions == nil ? item.format:"actions")+".png"))
    }
    let demo = Notebook(url:URL(fileURLWithPath:"render.db"))
    let first = try demo.library(.add("/Demo/Takt")).current!
    _ = try demo.library(.add("/Demo/Studio"))
    let library = try demo.library(.create(first.space,"会話ツリーの調整"))
    for scheme in [ColorScheme.light,.dark] {
        let panel = BackupPanel(store:Backups(url:demo.url),working:.constant(false),restored:{})
        let backup = NSHostingView(rootView:panel.padding().frame(width:scheme == .dark ? 426 : 350).background(scheme == .dark ? Color(rgb:0x22232c) : Color.white).environment(\.colorScheme,scheme))
        backup.frame = NSRect(origin:.zero,size:backup.fittingSize)
        backup.layoutSubtreeIfNeeded()
        let rep = backup.bitmapImageRepForCachingDisplay(in:backup.bounds)!
        backup.cacheDisplay(in:backup.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "backup-dark.png" : "backup-light.png"))
        let create = LibraryDialog(prompt:.create(LocalSpace(id:"remote",path:"/demo",deleted:false,
            remote:RemoteFolder(registration:"r",server:"host",label:"devbox",path:"/Demo/Takt"))),apply:{_ in fatalError("auto create")})
        let createHost = NSHostingView(rootView:create.background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme))
        createHost.frame = NSRect(origin:.zero,size:createHost.fittingSize)
        createHost.layoutSubtreeIfNeeded()
        let sessionImage = createHost.bitmapImageRepForCachingDisplay(in:createHost.bounds)!
        createHost.cacheDisplay(in:createHost.bounds,to:sessionImage)
        try sessionImage.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "session-dark.png":"session-light.png"))
        for phrase in ["キャンセル。","取り消して","やめて"] {
            precondition(LibraryDialog.cancelsRemoval(DictationResult(text:phrase,finalized:true,status:"")))
            precondition(!LibraryDialog.cancelsRemoval(DictationResult(text:phrase,finalized:false,status:"")))
        }
        for phrase in ["削除して","はい","キャンセルしない","やめてから削除",""] {
            precondition(!LibraryDialog.cancelsRemoval(DictationResult(text:phrase,finalized:true,status:"")))
        }
        let removal = LibraryDialog(prompt:.remove(.workspace(first.space,library.children(first.space)),"devbox · /Demo/Takt"),apply:{_ in fatalError("automatic deletion")})
        let sheet = NSHostingView(rootView:removal.background(scheme == .dark ? Color(rgb:0x22232c) : Color.white).environment(\.colorScheme,scheme))
        sheet.frame = NSRect(origin:.zero,size:sheet.fittingSize)
        sheet.layoutSubtreeIfNeeded()
        let trashImage = sheet.bitmapImageRepForCachingDisplay(in:sheet.bounds)!
        sheet.cacheDisplay(in:sheet.bounds,to:trashImage)
        try trashImage.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "trash-dark.png":"trash-light.png"))
        print("PASS trash voice cancellation / final only / compound and negative ignored")
        let priorName = "開発メモ（復元）"
        for (spoken,finalized,expected) in [(" 新しい会話 ",true,"新しい会話"),("途中",false,priorName),
                                           (" ",true,priorName),(String(repeating:"行",count:101),true,priorName),
                                           ("削除して",true,"削除して")] {
            let result = DictationResult(text:spoken,finalized:finalized,status:"")
            precondition(LibraryDialog.spokenName(result,keeping:priorName) == expected)
        }
        print("PASS session name / final replacement / literal commands / partial, empty and overlong keep suggestion")
        let dialog = LibraryDialog(prompt:.renameRestore(first,"開発メモ（復元）","devbox · /Demo/Takt"),apply:{_ in})
        let host = NSHostingView(rootView:dialog.background(scheme == .dark ? Color(rgb:0x22232c) : Color.white).environment(\.colorScheme,scheme))
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let image = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:image)
        let filename = scheme == .dark ? "restore-dark.png" : "restore-light.png"
        try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:filename))
    }
    let duplicates = try demo.library(.create(first.space,"会話ツリーの調整"))
    for scheme in [ColorScheme.light,.dark] {
        let width:CGFloat = scheme == .dark ? 206 : 270
        let nav = NSHostingView(rootView:SideTree(library:duplicates,size:13,accent:Color(red:0.57,green:0.66,blue:1),choose:{},request:{_ in},apply:{_ in}).padding(8).frame(width:width,height:350).background(scheme == .dark ? Color(rgb:0x212538) : Color.white).environment(\.colorScheme,scheme))
        nav.frame = NSRect(x:0,y:0,width:width,height:350)
        nav.layoutSubtreeIfNeeded()
        let sideImage = nav.bitmapImageRepForCachingDisplay(in:nav.bounds)!
        nav.cacheDisplay(in:nav.bounds,to:sideImage)
        try sideImage.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "navigation.png" : "navigation-light.png"))
    }
    let main = ThreadNode(id:"1",title:"メイン",parent:"",head:"a",fork:"")
    let side = ThreadNode(id:"2",title:"空のキューの挙動",parent:"1",head:"b",fork:"a",purpose:.review)
    let history = History(branches:[main,side],current:side)
    for scheme in [ColorScheme.dark,.light] {
        let defaults = UserDefaults(suiteName:"fixture."+UUID().uuidString)!
        defaults.register(defaults:["jev.enabled":true,"jev.model":"jev-latest"])
        let example = JevReceipt(model:"jev-fixture",usage:.init(input_tokens:120,output_tokens:12))
        let settings = JevPreferences(trial:scheme == .light ? JevTrial(key:"trial-fixture",model:"jev-trial"):JevTrial(),status:scheme == .dark ? "想定と一致 · 差分を表示（実行なし）\n"+example.summary : "",presence:scheme == .dark ? .saved : .missing)
            .defaultAppStorage(defaults).padding(18).frame(width:430)
            .background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme)
        let prefs = NSHostingView(rootView:settings)
        prefs.frame = NSRect(origin:.zero,size:prefs.fittingSize)
        prefs.layoutSubtreeIfNeeded()
        let capture = prefs.bitmapImageRepForCachingDisplay(in:prefs.bounds)!
        prefs.cacheDisplay(in:prefs.bounds,to:capture)
        try capture.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "jev-settings-dark.png":"jev-settings-light.png"))
        let fallback = CommandInput(input:"さっきの変更を並べて見たい",message:"Jev の応答が時間内に届きませんでした。操作を手動で選択できます。",library:library,hosts:[],history:history,apply:{_,_ in})
        let host = NSHostingView(rootView:fallback.frame(width:scheme == .dark ? 300:450).defaultAppStorage(defaults).background(scheme == .dark ? Color(rgb:0x22232c) : Color.white).environment(\.colorScheme,scheme))
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "jev-dark.png":"jev-light.png"))
        var discussion = history
        discussion.messages = [Message(id:"a",body:"再生が停止する条件を確認",origin:"1",role:"user"),
                               Message(id:"b",body:"次の曲があるときだけ再生を切り替えます。最後の曲では現在の再生位置を維持します。",origin:"2",role:"Codex")]
        let candidates = OperationRequest(intent:.fork).targets(library,hosts:[],history:discussion)
        let multi = SpokenTargetPicker(options:OperationRequest.mergeTargets(discussion.messages),multiple:true,select:{_ in fatalError("unexpected merge")},text:"1番と2番")
        let preview = NSHostingView(rootView:multi.background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme))
        preview.frame = NSRect(origin:.zero,size:preview.fittingSize)
        preview.layoutSubtreeIfNeeded()
        let screenshot = preview.bitmapImageRepForCachingDisplay(in:preview.bounds)!
        preview.cacheDisplay(in:preview.bounds,to:screenshot)
        try screenshot.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "merge-voice-dark.png":"merge-voice-light.png"))
        let selector = SpokenTargetPicker(options:candidates,select:{_ in fatalError("unexpected selection")},text:"2番")
        let selection = NSHostingView(rootView:selector.background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme))
        selection.frame = NSRect(origin:.zero,size:selection.fittingSize)
        selection.layoutSubtreeIfNeeded()
        let pic = selection.bitmapImageRepForCachingDisplay(in:selection.bounds)!
        selection.cacheDisplay(in:selection.bounds,to:pic)
        try pic.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "target-dark.png":"target-light.png"))
        for (title,phrase,action) in [("open-file","Player.swiftを開いて",TaktIntent.openFile),("commands","空のキューの挙動の分岐を開いて",TaktIntent.openBranch),("spoken-fork","レビュー用に分岐して",.forkReview),("jev-target","さっきの件で話を分けたい",.fork)] {
            let input = CommandInput(input:phrase,result:action,library:library,hosts:[],history:discussion,tree:[.init(path:"Sources/Player.swift",file:true,scope:.init(session:"s",branch:"b",host:"local",root:"/demo"))],apply:{_,_ in fatalError("unexpected operation")})
            let dialog = NSHostingView(rootView:input.frame(width:scheme == .dark ? 300:450).background(scheme == .dark ? Color(rgb:0x22232c) : Color.white).environment(\.colorScheme,scheme))
            dialog.frame = NSRect(origin:.zero,size:dialog.fittingSize)
            dialog.layoutSubtreeIfNeeded()
            let image = dialog.bitmapImageRepForCachingDisplay(in:dialog.bounds)!
            dialog.cacheDisplay(in:dialog.bounds,to:image)
            try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:title+(scheme == .dark ? "-dark.png" : "-light.png")))
        }
    }
    let detail = ThreadNode(id:"3",title:"再生位置への影響",parent:"2",head:"c",fork:"b")
    let sibling = ThreadNode(id:"4",title:"テストの観点",parent:"1",head:"d",fork:"a")
    let nodes = [main,side,detail,sibling]
    let folded = History(branches:nodes,current:detail,collapsed:["2"])
    let outline = BranchOutline(folded)
    precondition(outline.rows.map(\.id) == ["1","2","4"] && outline.selection == "2" && outline.rows[1].hidden == 1)
    let nested = BranchOutline(History(branches:nodes,current:detail,collapsed:["1","2"]))
    precondition(nested.rows.count == 1 && nested.rows[0].hidden == 3 && nested.selection == "1")
    let expanded = History(branches:nodes,current:detail)
    let openOutline = BranchOutline(expanded)
    precondition(openOutline.selection == "3" && openOutline.rows[2].guides == [1] && openOutline.rows[3].guides.isEmpty)
    for (name,sample,width,scheme) in [("tree-folded",folded,290,ColorScheme.dark),("tree-open",expanded,360,.light)] {
        let view = BranchTree(history:sample,accent:.indigo){_ in}
            .padding().frame(width:CGFloat(width),height:222)
            .background(scheme == .dark ? Color(rgb:0x22232c):Color.white)
            .environment(\.colorScheme,scheme)
        let host = NSHostingView(rootView:view)
        host.frame = NSRect(x:0,y:0,width:width,height:222)
        host.layoutSubtreeIfNeeded()
        let image = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:name+".png"))
    }
    print("PASS branch outline / hidden selection / nested counts / sibling guides")
    for (name,width,scheme) in [("return-dark",320,ColorScheme.dark),("return-light",260,ColorScheme.light)] {
        let view = BranchTree(history:History(branches:[main,side],current:main,collapsed:[main.id]),accent:.indigo,recentChild:side){_ in}
            .padding().frame(width:CGFloat(width),height:130)
            .background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme)
        let host = NSHostingView(rootView:view)
        host.frame = NSRect(x:0,y:0,width:width,height:130)
        host.layoutSubtreeIfNeeded()
        let image = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:name+".png"))
    }
    let tree = NSHostingView(rootView:BranchTree(history:history,accent:.indigo){_ in }.padding().frame(width:320,height:164).background(Color.black).environment(\.colorScheme,.dark))
    tree.frame = NSRect(x:0,y:0,width:320,height:164)
    tree.layoutSubtreeIfNeeded()
    let bitmap = tree.bitmapImageRepForCachingDisplay(in:tree.bounds)!
    tree.cacheDisplay(in:tree.bounds,to:bitmap)
    try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"branches.png"))
    for (name,w,h,scheme) in [("dark",1024,710,ColorScheme.dark),("compact",680,540,.dark),("compact-light",720,620,.light),("compact-output",680,540,.dark),("compact-drawer",680,540,.light),("light",850,520,.light),("large",1100,745,.dark),("narrow",850,520,.dark)] {
        let v = NSHostingView(rootView: WorkspaceView(testOffset: ["large","narrow"].contains(name) ? 5 : 0,testDrawer:name == "compact-drawer",testOutput:name == "compact-output").frame(width:CGFloat(w),height:CGFloat(h)).environment(\.colorScheme,scheme))
        v.frame = NSRect(x:0,y:0,width:w,height:h)
        v.layoutSubtreeIfNeeded()
        guard let b = v.bitmapImageRepForCachingDisplay(in:v.bounds) else {continue}
        v.cacheDisplay(in:v.bounds,to:b)
        try b.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:name+".png"))
    }
 }
}

@MainActor private func verifyLongDiff() throws {
    let patch = "@@ -1,1200 +1,1200 @@\n" + (1...1200).map { i in
        " " + (i == 973 ? "復元対象 973" : "line \(i) " + String(repeating:"日本語の折り返し ",count:i % 5))
    }.joined(separator:"\n")
    let rows = PatchRow.parse(patch)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {try? FileManager.default.removeItem(at:dir)}
    let store = Notebook(url:dir.appendingPathComponent("reader.sqlite"))
    let session = try store.library(.add("/fixture")).current!
    let branch = try store.history("/fixture",session:session).current!.id
    for (width,right) in [(650,true),(1050,false)] {
        let source = QuoteSource(path:"Player.swift",diff:true,content:patch)
        let saved = ReaderState(host:"fixture",path:"Player.swift",diff:true,visible:false,changesOnly:true,
                                expanded:[],selection:nil,digest:source.digest,x:0,y:0,split:true,
                                splitSelection:PatchSelection(right:right,anchor:973,end:973))
        try store.saveReader(saved,session:session,branch:branch)
        let loaded = try Notebook(url:store.url).readerState(session,host:"fixture",branch:branch)
        let restored = loaded?.restoredSelection(patch,rows:rows)
        precondition(restored == saved.splitSelection)
        let dark = !right
        let split = Comparison(rows:rows,size:13,accent:Color(red:1,green:0,blue:1),path:"Player.swift",cite:{_ in},
                               selection:.constant(restored))
        let frame = NSRect(x:0,y:0,width:CGFloat(width),height:410)
        let root = split.frame(width:frame.width,height:frame.height)
            .background(dark ? Color.black : Color.white).environment(\.colorScheme,dark ? .dark : .light)
        let host = NSHostingView(rootView:root)
        let window = NSWindow(contentRect:frame,styleMask:.borderless,backing:.buffered,defer:false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.5))
        let image = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"split-long-\(width).png"))
        // Only the selected row has the test accent. Check both sides of the divider.
        func stripe(_ rightSide:Bool)->[Int] {
            let x = image.pixelsWide * (rightSide ? 9 : 4) / 10
            return (image.pixelsHigh/4..<image.pixelsHigh*4/5).filter { y in
                guard let rgb = image.colorAt(x:x,y:y)?.usingColorSpace(.sRGB) else {return false}
                return min(rgb.redComponent,rgb.blueComponent) - rgb.greenComponent > 0.12
            }
        }
        let selected = stripe(right)
        precondition(selected.count >= 10 && stripe(!right).isEmpty,"Missing or misplaced Diff selection")
        let center = Double(selected[selected.count/2])/Double(image.pixelsHigh)
        precondition((0.45...0.65).contains(center),"Diff did not center the restored row")
        print("PASS long Diff / SQLite / width \(width) / selected row 973 / center \(center)")
    }
}

@MainActor private final class DraftFixture:ObservableObject {
    @Published var comment = ""
    @Published var radius = 14.0
    @Published var tint:PreviewTint = .app
    @Published var visible = true
}

private struct DraftHost:View {
    @ObservedObject var input:DraftFixture
    let version:VisualVersion
    let item:Artifact
    var body:some View {
        if input.visible {
            EvaluationPanel(item:item,version:version,comment:$input.comment,radius:$input.radius,tint:$input.tint){_,_ in
                fatalError("unexpected revision request")
            }
        }
    }
}

@MainActor private func verifyVisualDraft(_ item:Artifact)throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {try? FileManager.default.removeItem(at:dir)}
    let store = Notebook(url:dir.appendingPathComponent("draft.sqlite"))
    let initial = try store.history("test")
    let request = try store.history("test",.append(initial.current!,"fixture","user"))
    let response = "```takt-artifact\n"+(try item.visualJSON())+"\n```"
    let reply = try store.history("test",.append(request.current!,response,"Pi"))
    let version = VisualVersion(url:store.url,message:reply.current!.head,artifact:item.id)
    let answers = Evaluation.checks.map { ($0.0,Evaluation.Answer(type:"choice",choice:.revise,confidence:0.97)) }
    try version.update(comment:"",radius:14,score:Evaluation(answers:Dictionary(uniqueKeysWithValues:answers),receipt:JevReceipt(model:"jev-fixture",usage:.init(input_tokens:120,output_tokens:12))),model:"jev-latest")
    let input = DraftFixture()
    let host = NSHostingView(rootView:DraftHost(input:input,version:version,item:item).frame(width:300,height:300).background(Color(rgb:0x22232c)).environment(\.colorScheme,.dark))
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:480,height:300),styleMask:.borderless,backing:.buffered,defer:false)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    func tick(_ seconds:Double) {RunLoop.main.run(until:Date(timeIntervalSinceNow:seconds))}
    tick(0.2)
    func capture(_ name:String)throws {
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:name+".png"))
    }
    try capture("evaluation-current")
    input.comment = "first"
    input.radius = 18
    input.tint = .rose
    tick(0.8)
    let saved = try version.read()
    precondition(saved.comment == "first" && saved.radius == 18 && saved.tint == .rose)
    try capture("evaluation-stale")
    let captureVoice = BranchCapture()
    captureVoice.speech.testAccess = {_ in true}
    captureVoice.begin(.visualComment,draft:input.comment)
    let deadline = Date().addingTimeInterval(2)
    while !captureVoice.speech.recording && Date() < deadline {tick(0.01)}
    precondition(captureVoice.speech.recording)
    captureVoice.speech.transcript = "再生位置を保持"
    captureVoice.release()
    captureVoice.speech.complete("確定",final:true)
    let appended = "first\n再生位置を保持"
    captureVoice.accept(appended,purpose:.visualComment,
                        draft:Binding(get:{input.comment},set:{input.comment=$0}))
    tick(0.8)
    let reopened = Notebook(url:store.url)
    let unchanged = try reopened.history("test")
    let comment = try VisualVersion(url:reopened.url,message:reply.current!.head,artifact:item.id).read()
    precondition(comment.comment == appended && unchanged.current?.head == reply.current?.head &&
                 unchanged.messages.count == reply.messages.count && comment.tint == .rose && comment.radius == 18)
    print("PASS visual comment / recording key / confirmed append / SQLite reopen / no new chat")
    input.tint = .mint
    input.comment = "second"
    tick(0.05)
    input.visible = false
    tick(0.1)
    let last = try version.read()
    precondition(last.comment == "second" && last.radius == 18 && last.tint == .mint)
    print("PASS SwiftUI visual draft / idle save / immediate departure")
}

@MainActor private func verifyOfflineWindow(_ preview:Artifact)throws {
    let db = Notebook(url:URL(fileURLWithPath:"offline.sqlite"))
    let session = try db.library(.add("/Demo/Studio")).current!
    let main = try db.history(session.path,session:session).current!
    let note = try db.history(session.path,.append(main,"変更の確認画面を見せて","user"),session:session).current!
    let body = "変更件数と差分を開くボタンをまとめました。\n```takt-artifact\n"+(try preview.visualJSON())+"\n```"
    let answer = try db.history(session.path,.append(note,body,"Pi"),session:session).current!
    var saved = ReaderState(host:"test",path:"",diff:false,visible:true,changesOnly:true,expanded:[],selection:nil,digest:nil,x:0,y:0)
    saved.visual = .init(message:answer.head,artifact:preview.id)
    try db.saveReader(saved,session:session,branch:answer.id)
    for (scheme,width,height) in [(ColorScheme.dark,1100.0,710.0),(.light,850,520),(.dark,680,540),(.light,680,540)] {
        var finished = false
        var navigate:((TaktIntent)->Bool)?
        var panel = WorkspaceView(offlineStore:db) { branch,page,connected,issue in
            precondition(branch == answer.id && page == 3 && !connected && issue == "Takt Server 未接続")
            finished = true
        }
        panel.testNavigation = {navigate = $0}
        let host = NSHostingView(rootView:panel.frame(width:width,height:height).environment(\.colorScheme,scheme))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:width,height:height),styleMask:.borderless,backing:.buffered,defer:false)
        window.contentView = host
        let deadline = Date().addingTimeInterval(4)
        while !finished && Date() < deadline {RunLoop.main.run(until:Date().addingTimeInterval(0.05))}
        precondition(finished)
        RunLoop.main.run(until:Date().addingTimeInterval(0.35))
        host.layoutSubtreeIfNeeded()
        if width < 850 {
            guard let move = navigate else {fatalError("missing compact navigation")}
            precondition(move(.preview))
            precondition(!move(.revealBranch))
            precondition(move(.files))
            precondition(!move(.revealBranch))
            precondition(move(.diagram))
            precondition(!move(.revealBranch))
            if scheme == .dark {precondition(move(.preview))}
            RunLoop.main.run(until:Date().addingTimeInterval(0.35))
            host.layoutSubtreeIfNeeded()
            print("PASS compact workspace / restored Preview / branches / files / diagram")
        }
        let bitmap = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:bitmap)
        try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:(width < 850 ? "small-":"")+(scheme == .dark ? "offline-dark.png":"offline-light.png")))
        navigate = nil
        window.contentView = nil
    }
    print("PASS workspace startup / Rex unavailable / conversation and Preview / normal and narrow")
    verifyWakeWindow(db,branch:answer.id)
}

@MainActor private func verifyWakeWindow(_ db:Notebook,branch:String) {
    let phase = OSAllocatedUnfairLock(initialState:0)
    let rex = Rex { args in
        let step = phase.withLock { $0 }
        switch args {
        case ["hosts","--json"]: return Data(#"{"hosts":[]}"#.utf8)
        case ["api","call","server.status"]: return Data(#"{"host_id":"test"}"#.utf8)
        case ["ls","--json"]:
            let ids = step == 0 ? ["original"] : ["new","original"]
            return try JSONSerialization.data(withJSONObject:["sessions":ids.map {["session_id":$0,"label":$0]}])
        case ["block","ls","-s","original","--json"]:
            let ids = step == 0 ? ["old"] : step == 1 ? ["other","old"] : ["other"]
            return try JSONSerialization.data(withJSONObject:["blocks":ids.map {
                ["block_id":$0,"host_id":"test","creator_name":"com.superlogical.terminal"]
            }])
        default:
            precondition(step == 0 && args.starts(with:["block","call","-b","old","list_dir"]))
            return Data(#"{"status":"ok","entries":[],"truncated":false}"#.utf8)
        }
    }
    var results = [(Bool,String)]()
    let view = WorkspaceView(offlineStore:db,testRex:rex) { id,page,connected,issue in
        precondition(id == branch && page == 3)
        results.append((connected,issue))
    }
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1100,height:710),styleMask:.borderless,backing:.buffered,defer:false)
    window.contentView = NSHostingView(rootView:view.frame(width:1100,height:710))
    for step in 0...2 {
        if step > 0 {
            let center = NSWorkspace.shared.notificationCenter
            center.post(name:NSWorkspace.willSleepNotification,object:nil)
            RunLoop.main.run(until:Date().addingTimeInterval(0.08))
            phase.withLock { $0 = step }
            center.post(name:NSWorkspace.didWakeNotification,object:nil)
        }
        let deadline = Date().addingTimeInterval(5)
        while results.count <= step && Date() < deadline {RunLoop.main.run(until:Date().addingTimeInterval(0.05))}
        precondition(results.count == step+1 && results[step].0 == (step < 2))
        if step == 2 {precondition(results[step].1.contains("再送していません"))}
    }
    window.contentView = nil
    print("PASS SwiftUI wake / reordered sessions and blocks / disconnected on replacement / no resend")
}

@MainActor private func verifySpeechDelivery() {
    let notifications = NotificationCenter()
    let dictation = Dictation(notifications:notifications)
    func leave() {notifications.post(name:NSApplication.willResignActiveNotification,object:NSApp)}
    for recording in [false,true] {
        dictation.busy = true
        dictation.recording = recording
        dictation.volume = 0.5
        dictation.transcript = "ワークスペースを削除して"
        leave()
        precondition(!dictation.busy && !dictation.recording && !dictation.finalized)
        precondition(dictation.volume == 0 && dictation.result.text.isEmpty && dictation.result.issue != nil)
    }
    dictation.busy = true
    dictation.recording = true
    dictation.transcript = "確定待ち"
    dictation.finish()
    leave()
    precondition(dictation.finishing && dictation.busy && dictation.transcript == "確定待ち")
    dictation.complete("完了",final:true)
    leave()
    precondition(dictation.finalized && dictation.result.text == "確定待ち")
    dictation.cancel()
    precondition(dictation.transcript.isEmpty && !dictation.finalized)
    print("PASS dictation / resign while preparing or recording / discard partial / preserve stopped and final / cancel")
    let source = QuoteSource(path:"Player.swift",diff:true,content:"",selectedLines:[7,8])
    let selection = ContextTray.Item(text:"Diff",pinned:false,source:source)
    let context = RecentReferences().capture(in:ReferenceScope(session:"s",branch:"b",host:"local",root:"/test"),selection:selection,tray:ContextTray())
    var deliveries = [DictationResult]()
    let observer = dictation.$busy.dropFirst().sink { active in
        if !active {deliveries.append(dictation.result)}
    }
    for (text,final) in [("ここだけ修正",true),("ここだけ修正",false),(" ",true)] {
        dictation.busy = true
        dictation.status = "文字起こし中…"
        dictation.transcript = text
        dictation.complete(final ? "認識成功":"時間切れ",final:final)
    }
    observer.cancel()
    precondition(deliveries.count == 3 && deliveries[0].issue == nil)
    precondition(deliveries[1].issue == "時間切れ" && deliveries[2].issue != nil)
    let text = deliveries[0].text
    let items = context.candidates(text)
    precondition(items == [selection])
    precondition(RequestPreset.resolve(draft:text,sources:items!.compactMap(\.source),canEdit:true) == .selectedEdit)
    print("PASS voice completion / synchronous delivery / selected Diff edit / timeout / empty")
}

@MainActor private func verifyMergeSourceView() throws {
    let messages = [Message(id:"one",body:"曲が残っていないときはどうする？",origin:"child",role:"user"),
                    Message(id:"two",body:"キューが空なら現在の曲を維持します。",origin:"child",role:"Pi")]
    let snapshot = MergeSnapshot(id:"merge",title:"空のキューの挙動",messages:messages)
    for scheme in [ColorScheme.dark,.light] {
        let node = ThreadNode(id:"child",title:snapshot.title,parent:"main",head:scheme == .dark ? "three":"two",fork:"start")
        let view = MergeSourcePanel(snapshot:snapshot,source:node){fatalError("unexpected navigation")}
            .background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme)
        let host = NSHostingView(rootView:view)
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let image = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "merge-later.png":"merge-current.png"))
    }
}

@MainActor private func verifyDelayedPermissions() {
    func wait(_ seconds:Double = 3,until condition:()->Bool) {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until:Date().addingTimeInterval(0.01))
        }
        precondition(condition(),"dictation transition timed out")
    }
    let center = NotificationCenter()
    let voice = Dictation(notifications:center)
    voice.testAccess = {mic in precondition(mic);return true}
    voice.testLimit = .milliseconds(200)
    voice.requestLevelTest()
    wait {voice.recording}
    precondition(voice.levelOnly)
    voice.updateVolume(0.6)
    voice.updateVolume(0.1)
    wait {!voice.busy}
    precondition(voice.measuredPeak == 0.6 && !voice.finalized && voice.transcript.isEmpty && !voice.levelOnly)
    voice.requestLevelTest()
    wait {voice.recording}
    voice.finish()
    precondition(voice.measuredPeak == 0 && !voice.busy)
    voice.requestLevelTest()
    wait {voice.recording}
    voice.cancel()
    precondition(voice.measuredPeak == nil && !voice.busy)
    voice.testLimit = nil
    print("PASS level only / microphone permission alone / peak / timeout / silence / cancel")
    for microphone in [false,true] {
        var calls = [Bool]()
        var permission:CheckedContinuation<Bool,Never>?
        var returned = false
        voice.testAccess = { isMic in
            calls.append(isMic)
            if isMic != microphone {return true}
            let answer = await withCheckedContinuation {permission = $0}
            returned = true
            return answer
        }
        voice.requestStart()
        wait {permission != nil}
        precondition(voice.busy && !voice.recording)
        if microphone {voice.cancel()}
        else {center.post(name:NSApplication.willResignActiveNotification,object:NSApp)}
        precondition(!voice.busy && !voice.recording)
        voice.testAccess = {_ in true}
        voice.requestStart()
        wait {voice.recording}
        voice.transcript = "新しい録音"
        permission!.resume(returning:true)
        wait {returned}
        precondition(voice.recording && voice.transcript == "新しい録音")
        precondition(calls == (microphone ? [false,true]:[false]))
        voice.cancel()
    }
    for microphone in [false,true] {
        voice.testAccess = { $0 != microphone }
        voice.requestStart()
        wait {voice.status.contains("許可が必要")}
        precondition(!voice.busy && !voice.recording && voice.status.contains(microphone ? "マイク":"音声認識"))
        voice.cancel()
    }
    print("PASS speech / delayed grants after cancellation and restart / both denials")
    voice.testInput = "fixture-A"
    voice.testAccess = { [weak voice] microphone in
        if microphone {voice?.testInput = "fixture-B"}
        return true
    }
    voice.requestStart()
    wait {voice.status.contains("入力マイクの設定が変わりました")}
    precondition(!voice.busy && !voice.recording && !voice.finalized)
    voice.cancel()
    print("PASS speech / microphone selection changed while awaiting permission")
    let realtime = ProcessInfo.processInfo.environment["TAKT_REALTIME_RECORDING_TEST"] == "1"
    voice.testAccess = {_ in true}
    if !realtime {voice.testLimit = .milliseconds(120)}
    let start = Date()
    voice.requestStart()
    wait {voice.recording}
    voice.transcript = "途中の文章"
    wait(realtime ? 130:3) {voice.finishing}
    precondition(Date().timeIntervalSince(start) >= (realtime ? 119.9:0.11))
    precondition(!voice.recording && voice.busy)
    voice.finish()
    wait(8) {!voice.busy}
    precondition(!voice.finalized && voice.transcript == "途中の文章" && voice.result.issue != nil)
    print("PASS speech / capture deadline / partial after 5s / elapsed",Date().timeIntervalSince(start))
}

@MainActor private final class JumpFixture:ObservableObject {
    @Published var request:ConversationJump?
    @Published var session = "local"
    @Published var branch = "parent"
    var positions:[String?] = []
    var y:CGFloat?
    var childY:CGFloat?
}
private struct JumpHost:View {
    @ObservedObject var model:JumpFixture
    var body:some View {
        ConversationScroll(initial:model.branch == "child" ? "12":nil,latest:"30",
                           jump:model.request?.scoped(session:model.session,branch:model.branch),save:{model.positions.append($0)}) {
            LazyVStack {
                ForEach(1...30,id:\.self) { index in
                    Text("依頼 "+String(index)).frame(height:38)
                        .onGeometryChange(for:CGFloat.self){$0.frame(in:.named("commands")).minY}
                        action:{ y in if index == 5 {model.y = y}
                            if index == 12 {model.childY = y} }
                        .id(String(index))
                }
            }.scrollTargetLayout()
        }.id(model.session + model.branch).coordinateSpace(name:"commands")
    }
}
@MainActor private func verifyCommandJump() {
    let model = JumpFixture()
    let host = NSHostingView(rootView:JumpHost(model:model))
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:330,height:240),styleMask:.borderless,backing:.buffered,defer:false)
    window.contentView = host
    func tick() {
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.3))
    }
    tick()
    precondition(model.positions.isEmpty)
    for count in 1...2 {
        model.request = ConversationJump(message:"5",session:"local",branch:"parent")
        tick()
        precondition(abs(model.y ?? 1000)<3 && model.positions.count == count && model.positions.last == "5","jump y "+String(describing:model.y))
        model.request = nil
        tick()
        precondition(model.positions.count == count)
    }
    model.request = ConversationJump(message:"5",session:"local",branch:"parent")
    tick()
    precondition(model.positions.count == 3)
    model.branch = "child"
    tick()
    precondition(model.positions.count == 3 && abs(model.childY ?? 1000) < 3,"child reading position overwritten")
    model.session = "other"
    model.branch = "parent"
    tick()
    precondition(model.positions.count == 3,"jump escaped session")
    print("PASS terminal jump / shared message / child restored / other session ignored")
    print("PASS terminal history / scroll from newest to request / repeat / one position save per jump")
}

@MainActor private func verifyCommitRecordingKey() {
    let voice = Dictation()
    var listening = false
    var message = "既存の下書き"
    func controls(_ blocked:Bool = false)->CommitVoiceControls {
        CommitVoiceControls(speech:voice,listening:Binding(get:{listening},set:{listening=$0}),
                            message:Binding(get:{message},set:{message=$0}),attempted:blocked)
    }
    voice.testAccess = {_ in true}
    controls(true).begin()
    precondition(!listening)
    let panel = controls()
    panel.begin()
    precondition(listening)
    panel.endPress()
    RunLoop.main.run(until:Date().addingTimeInterval(0.05))
    precondition(!listening && !voice.busy)
    panel.begin()
    let deadline = Date().addingTimeInterval(2)
    while !voice.recording && Date() < deadline {RunLoop.main.run(until:Date().addingTimeInterval(0.01))}
    precondition(voice.recording)
    voice.transcript = "仮の入力"
    panel.endPress()
    precondition(listening && voice.finishing && message == "既存の下書き")
    voice.complete("確定",final:true)
    panel.endPress()
    precondition(listening && voice.finalized && message == "既存の下書き")
    panel.stopListening()
    precondition(!listening && voice.transcript.isEmpty && message == "既存の下書き")
    listening = true
    voice.transcript = "コミットして"
    voice.complete("途中",final:false)
    panel.applyTranscript()
    precondition(listening && message == "既存の下書き")
    voice.complete("確定",final:true)
    controls(true).applyTranscript()
    precondition(listening && message == "既存の下書き")
    panel.applyTranscript()
    panel.applyTranscript()
    precondition(!listening && voice.transcript.isEmpty && message == "既存の下書き\nコミットして")
    print("PASS commit recording key / immediate release / stop / separate confirmation / cancel / apply once")
}

@MainActor private func verifyBranchRecordingKey() {
    let capture = BranchCapture()
    let voice = capture.speech
    voice.testAccess = {_ in true}
    var draft = "既存"
    let binding = Binding(get:{draft},set:{draft=$0})
    capture.begin(.title,draft:draft)
    capture.release()
    RunLoop.main.run(until:Date().addingTimeInterval(0.05))
    precondition(!voice.busy && capture.target == nil)
    for purpose in [BranchSpeech.title,.reference,.conclusion,.visualComment] {
        draft = "既存"
        capture.begin(purpose,draft:draft)
        let deadline = Date().addingTimeInterval(2)
        while !voice.recording && Date() < deadline {RunLoop.main.run(until:Date().addingTimeInterval(0.01))}
        precondition(voice.recording)
        voice.transcript = "新規"
        capture.release()
        capture.accept("新規",purpose:purpose,draft:binding)
        precondition(voice.finishing && draft == "既存")
        voice.complete("確定",final:true)
        capture.accept("新規",purpose:purpose == .visualComment ? .title:.visualComment,draft:binding)
        capture.accept("別の値",purpose:purpose,draft:binding)
        precondition(draft == "既存")
        draft = "更新済み"
        capture.accept("新規",purpose:purpose,draft:binding)
        precondition(draft == "更新済み")
        draft = "既存"
        let expected = purpose.allowsAppend ? "既存\n新規":"新規"
        capture.accept(expected,purpose:purpose,draft:binding)
        precondition(draft == expected && capture.target == nil && voice.transcript.isEmpty)
    }
    print("PASS branch recording key / title / reference / append / early release / stale draft / separate confirmation")
}

@MainActor private func verifyJapaneseAssets() throws {
    var done = false
    Task { @MainActor in
        var calls = 0
        var state = JapaneseAssets.State.missing
        let model = JapaneseAssets(check:{state},install:{calls += 1;state = .installed})
        await model.confirmedInstall()
        await model.refresh()
        precondition(calls == 0 && model.state == .missing)
        state = .downloading
        await model.confirmedInstall()
        precondition(calls == 0 && model.state == .downloading)
        state = .missing
        await model.refresh()
        await model.confirmedInstall()
        await model.confirmedInstall()
        precondition(calls == 1 && !model.running && model.state == .installed)
        var resume:CheckedContinuation<Void,Never>?
        var progress = JapaneseAssets.State.missing
        let pending = JapaneseAssets(check:{progress},install:{
            calls += 1
            await withCheckedContinuation {resume = $0}
        })
        await pending.refresh()
        let task = Task {await pending.confirmedInstall()}
        while resume == nil {await Task.yield()}
        await pending.refresh()
        precondition(pending.state == .waiting && pending.running)
        await pending.confirmedInstall()
        progress = .downloading
        await pending.refresh()
        precondition(pending.state == .downloading && calls == 2)
        progress = .installed
        resume?.resume()
        await task.value
        precondition(pending.state == .installed && !pending.running)
        print("PASS Japanese assets / pending request / manual recheck / no second install / ready")
        let failing = JapaneseAssets(check:{.missing},install:{throw Failure("offline")})
        await failing.refresh()
        await failing.confirmedInstall()
        precondition(failing.state == .failed && !failing.running)
        await failing.refresh()
        precondition(failing.state == .missing)
        done = true
    }
    let deadline = Date().addingTimeInterval(2)
    while !done && Date() < deadline {RunLoop.main.run(until:Date().addingTimeInterval(0.01))}
    precondition(done)
    for dark in [true,false] {
        let row = JapaneseAssetsRow(state:.missing,running:false,refresh:{fatalError()},request:{fatalError()})
        let host = NSHostingView(rootView:row.padding(12).frame(width:dark ? 315:420)
            .background(dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,dark ? .dark:.light))
        host.frame = NSRect(origin:.zero,size:host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let image = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:dark ? "assets-dark.png":"assets-light.png"))
    }
    print("PASS Japanese assets / no automatic install / recheck / duplicate / failure and retry / light and dark")
}

private func verifyStereoSpeech() throws {
    let output = AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:16000,channels:1,interleaved:false)!
    for interleaved in [false,true] {
        let format = AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:48000,channels:2,interleaved:interleaved)!
        for active in [-1,0,1] {
            let input = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:2048)!
            input.frameLength = 2048
            for channel in 0..<2 {
                for i in 0..<2048 {
                    input.floatChannelData![channel][i*input.stride] = channel == active ? 0.1 * sin(Float(i) * .pi / 48):0
                }
            }
            precondition(abs(SpeechFrames.level(input) - (active < 0 ? 0:0.5)) < 0.001)
            let result = try SpeechFrames(from:format,to:output).convert(input)
            let samples = UnsafeBufferPointer(start:result.int16ChannelData![0],count:Int(result.frameLength))
            let peak = samples.map{abs(Int($0))}.max() ?? 0
            precondition(active < 0 ? peak < 5:peak > 500,"invalid stereo downmix")
        }
    }
    print("PASS stereo speech / left or right alone / silence / planar and interleaved / waveform and mono PCM")
}

@MainActor private func verifyReadingPosition() {
    func find(_ view:NSView) -> NSTextView? {
        if let text = view as? NSTextView {return text}
        for child in view.subviews {if let result = find(child) {return result}}
        return nil
    }
    let text = (0..<300).map{"+ let 行\($0) = \"🎵\""}.joined(separator:"\n")
    for diff in [false,true] {
        func reader(_ size:Double,_ color:Color) -> some View {
            SourceReader(text:text,diff:diff,size:size,accent:color,selection:.constant(nil)).frame(width:400,height:260)
        }
        let host = NSHostingView(rootView:reader(13,.blue))
        host.frame = CGRect(x:0,y:0,width:400,height:260)
        host.layoutSubtreeIfNeeded()
        let editor = find(host)!
        editor.layoutManager!.ensureLayout(for:editor.textContainer!)
        editor.scroll(NSPoint(x:0,y:1800))
        let initial = SourceReader.ReadingPosition(editor)!
        precondition(initial.character > 500)
        for (size,color) in [(18.0,Color.blue),(18.0,Color.pink),(13.0,Color.blue)] {
            host.rootView = reader(size,color)
            host.layoutSubtreeIfNeeded()
            let updated = find(host)!
            let font = updated.textStorage!.attribute(.font,at:0,effectiveRange:nil) as! NSFont
            precondition(font.pointSize == size)
            let after = SourceReader.ReadingPosition(updated)!
            precondition(initial.character == after.character,"reading position changed")
        }
    }
    print("PASS reader / code and diff / preserve visible Japanese line across zoom and accent changes")
}

@MainActor private func verifyTourPractice() throws {
    for scheme in [ColorScheme.dark,.light] {
        let view = NSHostingView(rootView:TourPractice(hold:scheme == .dark ? 13:0,toggle:false)
            .background(scheme == .dark ? Color(rgb:0x22232c):Color.white).environment(\.colorScheme,scheme))
        view.frame = NSRect(origin:.zero,size:view.fittingSize)
        view.layoutSubtreeIfNeeded()
        let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
        view.cacheDisplay(in:view.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:scheme == .dark ? "tour-dark.png":"tour-light.png"))
    }
    for hold in [0,13,19] {
        let rows = TourMapping.rows(hold,false)
        precondition(rows.count == 9)
        let keys = [("",hold == 0 ? 54:Int(HoldKey.keys[hold]!)),("K",40),("B",11),("\r",36),("E",14),("E",14),("\r",36),("\r",36),("\u{1b}",53)]
        let chord:NSEvent.ModifierFlags = [.command,.shift]
        let flags:[NSEvent.ModifierFlags] = [hold == 0 ? [.command]:[],chord,chord,chord,[.control,.command],chord,.command,[.control,.command],[]]
        for (index,key) in keys.enumerated() {
            for repeated in [false,true] {
                let e = NSEvent.keyEvent(with:hold == 0 && index == 0 && !repeated ? .flagsChanged:.keyDown,location:.zero,modifierFlags:flags[index],timestamp:1,windowNumber:0,context:nil,characters:key.0,charactersIgnoringModifiers:key.0,isARepeat:repeated,keyCode:UInt16(key.1))!
                let matched = rows.filter{$0.matches(e)}
                precondition(matched.map(\.id) == (repeated ? []:[rows[index].id]))
            }
        }
    }
    print("PASS TourBox practice / nine distinct keys / F13 F19 / review vs send / ignore repeat")
}
