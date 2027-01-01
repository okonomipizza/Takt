#if APP_RESTART_TEST
import AppKit
import SwiftUI

struct CommentSheetProbe:NSViewRepresentable {
    let title,comment:String
    final class Marker:NSView {
        var title = ""
        var comment = ""
    }
    func makeNSView(context:Context)->Marker {Marker()}
    func updateNSView(_ view:Marker,context:Context) {
        view.title = title
        view.comment = comment
    }
}

struct ReviewPageProbe:NSViewRepresentable {
    let isDraft,isHistory:Bool
    let history:String?
    final class Marker:NSView {
        var isDraft = false,isHistory = false
        var history:String?
    }
    func makeNSView(context:Context)->Marker {Marker()}
    func updateNSView(_ view:Marker,context:Context) {
        view.isDraft = isDraft
        view.isHistory = isHistory
        view.history = history
    }
}

struct OutgoingProbe:NSViewRepresentable {
    let text:String?
    final class Marker:NSView {var text:String?}
    func makeNSView(context:Context)->Marker {Marker()}
    func updateNSView(_ view:Marker,context:Context) {view.text = text}
}

struct ReferenceProbe:NSViewRepresentable {
    let detail:Bool
    let selection:Int?
    final class Marker:NSView {
        var detail = false
        var selection:Int?
    }
    func makeNSView(context:Context)->Marker {Marker()}
    func updateNSView(_ view:Marker,context:Context) {
        view.detail = detail
        view.selection = selection
    }
}

@MainActor enum RestartFixture {
    static var operationPosition:Int?
    static var editsStarted = false
    static let directory = Bundle.main.bundleURL.deletingLastPathComponent()
    static let store = Notebook(url:directory.appendingPathComponent("fixture.sqlite"))
    static let root = directory.appendingPathComponent("Studio",isDirectory:true)
    static let phase = try! String(contentsOf:directory.appendingPathComponent("phase"),encoding:.utf8)
    static let source = "let number = 42\n"
    static let prompt = "変更確認のプレビューを作って"
    static func verifyPreview(_ url:URL,history:History,artifact:Artifact?) {
        guard let artifact,let branch = history.current,
              let saved = try? VisualVersion(url:url,message:branch.head,artifact:artifact.id).read(),
              saved.prompt == prompt,saved.agent == "Pi",saved.comment == "余白を広げて",
              saved.tint == .mint,saved.radius == 20 else {fail("preview provenance or draft")}
    }
    static var draft:ComposerDraft {
        var tray = ContextTray()
        let quote = QuoteSource(path:"Number.swift",diff:false,content:source,selectedLines:[1])
        tray.add("Number.swift [コード 1 行目]\n42",pinned:true,source:quote)
        tray.add("表示例について")
        return ComposerDraft(text:"この数字の意味を説明して",tray:tray)
    }
    static func verifyReferences(prior:[NSWindow],read:()->ContextTray) async {
        func marker(_ view:NSView)->ReferenceProbe.Marker? {
            if let result = view as? ReferenceProbe.Marker {return result}
            for child in view.subviews {if let result = marker(child) {return result}}
            return nil
        }
        func popup(detail:Bool,selection:Int) async -> NSWindow {
            var state = "not mounted"
            for _ in 0..<25 {
                try? await Task.sleep(for:.milliseconds(80))
                for window in NSApp.windows {
                    guard let content = window.contentView,let probe = marker(content) else {continue}
                    state = "visible=\(window.isVisible), detail=\(probe.detail), row=\(probe.selection ?? -1)"
                    if window.isVisible,probe.detail == detail,probe.selection == selection {return window}
                }
            }
            fail("citation expected detail=\(detail), row=\(selection), actual "+state)
        }
        func press(_ window:NSWindow,_ key:String,_ code:UInt16,_ flags:NSEvent.ModifierFlags = []) async {
            guard let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,
                characters:key,charactersIgnoringModifiers:key,isARepeat:false,keyCode:code),
                window.performKeyEquivalent(with:event) else {fail("citation shortcut "+String(code))}
            try? await Task.sleep(for:.milliseconds(200))
        }
        let list = await popup(detail:false,selection:1)
        try? await Task.sleep(for:.milliseconds(250))
        let anchorFrame = list.frame
        await press(list,"\u{f700}",126,.option)
        await press(list,"p",35,.option)
        guard read().items.map(\.pinned) == [false,false] else {fail("citation previous")}
        await press(list,"p",35,.option)
        await press(list,"\u{f701}",125,.option)
        await press(list,"p",35,.option)
        guard read().items.map(\.pinned) == [true,true] else {fail("citation next")}
        await press(list,"p",35,.option)
        for _ in 0..<3 {
            await press(list,"\r",36)
            guard await popup(detail:true,selection:1) === list else {fail("extra detail window")}
            guard list.frame == anchorFrame else {fail("detail moved "+String(describing:anchorFrame)+" to "+String(describing:list.frame))}
            await press(list,"\u{f700}",126,.option)
            guard await popup(detail:true,selection:0) === list else {fail("previous quote")}
            await press(list,"p",35,.option)
            guard read().items.map(\.pinned) == [false,false] else {fail("detail unpin")}
            await press(list,"p",35,.option)
            guard read() == draft.tray else {fail("detail restore first")}
            await press(list,"\u{f701}",125,.option)
            guard await popup(detail:true,selection:1) === list else {fail("next quote")}
            await press(list,"p",35,.option)
            guard read().items.map(\.pinned) == [true,true] else {fail("detail pin")}
            await press(list,"p",35,.option)
            guard read() == draft.tray else {fail("detail restore second")}
            await press(list,"\u{1b}",53)
            guard await popup(detail:false,selection:1) === list,list.frame == anchorFrame,read() == draft.tray else {fail("citation close")}
        }
        print("PASS citation single popover / pin and unpin / detail navigation and pin on both rows / Esc / 3 cycles / preserved tray")
    }
    static func verifyComposer(_ composer:ComposerDraft,recipient:String,rex:Rex,snapshot:Snapshot?) async {
        guard let snapshot,composer == draft,recipient == Harness.pi.rawValue else {fail("composer or recipient")}
        do {
            let warnings = try await rex.checkSources(composer.tray.requestSources,root:root,remote:nil,
                                                      session:snapshot.session,host:snapshot.host)
            let expected = phase == "changed" ? ["コード · Number.swift（変更あり）"] : []
            guard warnings == expected else {fail("restored quote revision")}
            print("PASS restored composer / Pi / pinned source / temporary quote / revision",phase)
        } catch {fail("restored source check")}
    }
    static func fail(_ message:String) -> Never {
        FileHandle.standardError.write(Data(("FAIL "+message+"\n").utf8))
        exit(1)
    }
    static func prepare(_ rex:Rex) async {
        guard Bundle.main.bundleIdentifier?.hasPrefix("local.takt.restart.") == true,
              directory.lastPathComponent.hasPrefix("takt-restart."),["seed","restore","changed","reopen","edit"].contains(phase) else {fail("fixture isolation")}
        if phase == "changed" {
            guard let window = NSApp.windows.first(where:{$0.title == "Takt"}) else {fail("compact window")}
            window.setContentSize(NSSize(width:900,height:520))
        }
        let defaults = UserDefaults.standard
        let backups = Backups(url:store.url)
        let archiveURL = directory.appendingPathComponent("before.taktbackup")
        func verifySettings(_ settings:BackupPreferences) {
            guard settings.zoom == 2,settings.color == 3,settings.gloss == 0.72,
                  settings.code == 16,settings.follow,settings.model == "jev-upgrade-fixture"
            else {fail("appearance or model changed")}
        }
        if phase != "seed" {
            verifySettings(BackupPreferences(defaults))
            guard Bundle.main.object(forInfoDictionaryKey:"TaktReleaseRepository") as? String == "Example/NewBuild",
                  defaults.string(forKey:"updates.source") == "Example/Chosen",
                  !defaults.bool(forKey:"updates.daily") else {fail("release suggestion overwrote settings")}
            print("PASS update suggestion / preserved chosen repository / no automatic check",phase)
            guard defaults.integer(forKey:"takt.zoomSteps") == 2,
                  defaults.integer(forKey:HoldKey.preference) == 16,
                  defaults.bool(forKey:HoldKey.togglePreference),
                  defaults.string(forKey:"workspace") == root.path else {fail("settings after restart")}
            do {
                #if !LEGACY_SEED
                if phase == "reopen" || phase == "edit" {
                    let savedSession = try store.library(.load("")).current!
                    guard let expected = try store.localTerminal(savedSession) else {fail("missing terminal pin")}
                    let observed = try await rex.connectWorkspace(store:store,session:savedSession)
                    guard observed.sameTerminal(as:expected) else {fail("changed terminal after restart")}
                    print("PASS reopened local workspace / persisted local host, session and block",phase)
                }
                #endif
                if phase == "edit" {
                    let previous = try store.library(.load("")).current!
                    let reopened = try store.history(root.path,session:previous)
                    guard let saved = reopened.saved else {fail("missing fork draft")}
                    verifyPartialFork(reopened,composer:saved)
                }
                let archive = try backups.read(archiveURL)
                verifySettings(archive.settings)
                if phase == "restore" {
                    let suite = "local.takt.restore."+UUID().uuidString
                    let isolated = UserDefaults(suiteName:suite)!
                    defer {isolated.removePersistentDomain(forName:suite)}
                    isolated.set(13,forKey:HoldKey.preference)
                    archive.settings.apply(isolated)
                    verifySettings(BackupPreferences(isolated))
                    guard isolated.integer(forKey:HoldKey.preference) == 13,
                          !isolated.bool(forKey:"jev.enabled"),!isolated.bool(forKey:"jev.evaluate")
                    else {fail("backup activated device or external feature")}
                    print("PASS previous preferences / accent / gloss / text scaling / code size / Jev model / no opt-in")
                    let copy = directory.appendingPathComponent("recovered.sqlite")
                    try Backups(url:copy).restore(archive,current:BackupPreferences(defaults))
                    let recovered = Notebook(url:copy)
                    let session = try recovered.library(.load("")).current!
                    let history = try recovered.history(root.path,session:session)
                    let pages = try recovered.savedPages(session,history:history)
                    let expected = try String(contentsOf:directory.appendingPathComponent("expected"),encoding:.utf8)
                    guard history.saved == draft,history.recipient == .pi,let branch = history.current,pages.active == 3,history.branches.count == 2,
                          [session.id,branch.id,branch.head].joined(separator:"\n") == expected else {fail("restored backup mismatch")}
                    verifyPreview(copy,history:history,artifact:pages.entries[3]?.1)
                    print("PASS independently restored prior backup / session / branch / Preview / zoom")
                }
            } catch {fail("prior backup unreadable")}
            return
        }
        defaults.set(false,forKey:"updates.daily")
        defaults.set("Example/Chosen",forKey:"updates.source")
        defaults.set(2,forKey:"takt.zoomSteps")
        defaults.set(3,forKey:"takt.color")
        defaults.set(0.72,forKey:"takt.gloss")
        defaults.set(16.0,forKey:"takt.codeSize")
        defaults.set(true,forKey:"takt.followText")
        defaults.set("jev-upgrade-fixture",forKey:"jev.model")
        defaults.set(16,forKey:HoldKey.preference)
        defaults.set(true,forKey:HoldKey.togglePreference)
        do {
            try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
            try source.write(to:root.appendingPathComponent("Number.swift"),atomically:true,encoding:.utf8)
            let snapshot = try await rex.connectWorkspace()
            let session = try store.library(.add(root.path)).current!
            let main = try store.history(root.path,session:session).current!
            let first = try store.history(root.path,.append(main,"画面を見せて","user"),session:session).current!
            let branch = try store.history(root.path,.fork(first,first.head,"表示の確認"),session:session).current!
            let json = try String(contentsOf:Bundle.main.resourceURL!.appendingPathComponent("takt-artifact/references/preview.json"),encoding:.utf8)
            let reply = "表示例です。\n```takt-artifact\n"+json+"\n```"
            let run = UUID().uuidString
            let pending = try store.history(root.path,.begin(branch,run,prompt,.pi,"fixture",false),session:session).current!
            let last = try store.history(root.path,.finish(pending,run,reply,.completed),session:session).current!
            let version = VisualVersion(url:store.url,message:last.head,artifact:VisualReply(reply).items[0].id)
            try version.update(comment:"余白を広げて",radius:20,tint:.mint)
            _ = try store.history(root.path,.recipient(last,nil,.pi),session:session)
            _ = try store.history(root.path,.saveDraft(last,nil,draft),session:session)
            let digest = QuoteSource(path:"Number.swift",diff:false,content:source).digest
            var reader = ReaderState(host:snapshot.host,path:"Number.swift",diff:false,visible:false,changesOnly:false,expanded:[],
                selection:(source as NSString).range(of:"42"),digest:digest,x:0,y:0)
            reader.visual = .init(message:last.head,artifact:VisualReply(reply).items[0].id)
            try store.saveReader(reader,session:session,branch:last.id)
            try backups.save(backups.capture(BackupPreferences(defaults)),to:archiveURL)
            try [session.id,last.id,last.head].joined(separator:"\n").write(to:directory.appendingPathComponent("expected"),atomically:true,encoding:.utf8)
        } catch {fail("seed or local server unavailable")}
    }
    static func verify(session:LocalSession?,history:History,page:Int,visuals:[Int:(String,Artifact)],file:String,selected:String,issue:String,connected:Bool) {
        guard let session,let branch = history.current,connected else {fail("session or connection")}
        let expected = try? String(contentsOf:directory.appendingPathComponent("expected"),encoding:.utf8)
        guard [session.id,branch.id,branch.head].joined(separator:"\n") == expected,
              history.branches.count == 2,page == 3,visuals[3]?.0 == branch.head else {fail("branch or preview")}
        guard history.saved == draft,history.recipient == .pi,history.runs.count == 1,history.runs.values.first?.outcome == "completed" else {fail("saved draft or unexpected send")}
        verifyPreview(store.url,history:history,artifact:visuals[3]?.1)
        guard file == "Number.swift" else {fail("file")}
        if phase == "changed" {
            guard selected.isEmpty,issue.contains("選択範囲は解除") else {fail("stale selection")}
        } else {
            guard selected == "42",issue.isEmpty else {fail("range or issue")}
        }
        capture(phase)
        print("PASS Takt.app / "+phase+" / session / fork / Preview / source selection")
        fflush(nil)
        if phase != "changed" {NSApp.terminate(nil)}
    }
    static func verifyReopen(_ history:History,composer:ComposerDraft,active:Bool) {
        guard !active,let stopped = history.runs.values.first(where:{$0.outcome == "cancelled"}),
              history.runs.values.filter({$0.outcome == "completed"}).count == 2,
              history.messages.filter({$0.body == "中断テスト"}).count == 1,
              history.messages.contains(where:{$0.role == "Pi" && $0.body.hasSuffix("変更前は空のキューでも上書きしていました。")}),
              composer.text.isEmpty,composer.tray.items == [draft.tray.items[0]] else {fail("reopen after cancel")}
        verifyRun(history,run:stopped,interrupt:true)
        capture(phase)
        print("PASS app / reopened after cancellation / no pending run / preserved checkpoint and pin")
        fflush(nil)
    }
    static func verifyCommentSheet(title:String) async {
        guard let window = NSApp.windows.first(where:{$0.title == "Takt"}),window.attachedSheet == nil,
              let key = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[.control,.command],
                 timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,
                 characters:"y",charactersIgnoringModifiers:"y",isARepeat:false,keyCode:16),
              window.performKeyEquivalent(with:key) else {fail("comment shortcut")}
        func marker(_ view:NSView)->CommentSheetProbe.Marker? {
            if let result = view as? CommentSheetProbe.Marker {return result}
            for child in view.subviews {if let result = marker(child) {return result}}
            return nil
        }
        for _ in 0..<30 {
            if let view = window.attachedSheet?.contentView,let probe = marker(view),
               probe.title == title,probe.comment == "余白を広げて" {
                await partialShortcut(53)
                print("PASS restored Preview / Ctrl Cmd Y / saved comment and title / Esc")
                return
            }
            try? await Task.sleep(for:.milliseconds(100))
        }
        fail("comment sheet or restored draft")
    }
    #if !LEGACY_SEED
    static func verifyStagePanel(_ rex:Rex,_ target:CommitTarget,cancel:Bool) async throws {
        guard let main = NSApp.windows.first(where:{$0.title == "Takt"}) else {fail("stage window")}
        let before = try await rex.reviewStage(target)
        guard before.files == ["Number.swift"],before.patch.contains("+let number = 8") else {fail("stage patch")}
        for _ in 0..<100 {
            if main.attachedSheet != nil {break}
            try await Task.sleep(for:.milliseconds(50))
        }
        guard let panel = main.attachedSheet else {fail("stage sheet")}
        func press(_ flags:NSEvent.ModifierFlags,escape:Bool = false)->Bool {
            let chars = escape ? "\u{1b}":"\r"
            guard let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:panel.windowNumber,context:nil,
                characters:chars,charactersIgnoringModifiers:chars,isARepeat:false,keyCode:escape ? 53:36) else {return false}
            return panel.performKeyEquivalent(with:event)
        }
        try await Task.sleep(for:.milliseconds(450))
        _ = press(.command)
        try await Task.sleep(for:.milliseconds(250))
        guard main.attachedSheet === panel else {fail("stage with review key")}
        let unchanged = try await rex.reviewStage(target)
        guard unchanged.parent == before.parent,unchanged.author == before.author,unchanged.tree == before.tree else {fail("premature stage")}
        guard press(cancel ? []:[.control,.shift,.command],escape:cancel) else {fail("stage shortcut")}
        for _ in 0..<150 {
            if main.attachedSheet == nil {break}
            try await Task.sleep(for:.milliseconds(80))
        }
        guard main.attachedSheet == nil else {fail("stage did not close")}
        if cancel {
            let after = try await rex.reviewStage(target)
            guard after.parent == before.parent,after.author == before.author,after.tree == before.tree else {fail("stage cancellation")}
        } else {
            var commit = target
            commit.staging = []
            let after = try await rex.reviewCommit(commit)
            guard after.tree == before.tree,after.parent == before.author else {fail("stage mismatch")}
        }
        print("PASS stage panel / review key ignored /",cancel ? "cancel":"approved tree")
    }
    static func verifyCommitPanel(_ rex:Rex,_ target:CommitTarget) async throws {
        guard phase == "edit",target.folder == nil,target.root == root,
              let main = NSApp.windows.first(where:{$0.title == "Takt"}) else {fail("commit fixture scope")}
        let before = try await rex.reviewCommit(target)
        guard before.files == ["Number.swift"],before.patch.contains("+let number = 8") else {fail("commit patch")}
        for _ in 0..<100 {
            if main.attachedSheet != nil {break}
            try await Task.sleep(for:.milliseconds(50))
        }
        guard let panel = main.attachedSheet else {fail("missing commit sheet")}
        func press(_ chars:String,_ code:UInt16,_ flags:NSEvent.ModifierFlags) -> Bool {
            guard let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:panel.windowNumber,context:nil,
                characters:chars,charactersIgnoringModifiers:chars,isARepeat:false,keyCode:code) else {return false}
            return panel.performKeyEquivalent(with:event)
        }
        for _ in 0..<100 {
            if press("e",14,[.control,.command]) {break}
            try await Task.sleep(for:.milliseconds(80))
        }
        func find(_ title:String,_ view:NSView)->NSButton? {
            if let button = view as? NSButton,button.title == title {return button}
            for child in view.subviews {if let button = find(title,child) {return button}}
            return nil
        }
        for cancel in [true,false] {
            try await Task.sleep(for:.milliseconds(450))
            guard press("\r",36,.command) else {fail("commit review shortcut")}
            try await Task.sleep(for:.milliseconds(650))
            guard let alert = panel.attachedSheet,let content = alert.contentView,
                  let approve = find("コミットする",content),let reject = find("キャンセル",content) else {fail("commit buttons")}
            let staged = try await rex.reviewCommit(target)
            guard staged.parent == before.parent,staged.tree == before.tree else {fail("premature commit")}
            (cancel ? reject:approve).performClick(nil)
            try await Task.sleep(for:.milliseconds(500))
            if cancel {
                let after = try await rex.reviewCommit(target)
                guard after.parent == before.parent,after.tree == before.tree,main.attachedSheet === panel else {fail("cancelled commit")}
            }
        }
        for _ in 0..<100 {
            if main.attachedSheet == nil {print("PASS commit panel / voice draft / cancel / review again / approve");return}
            try await Task.sleep(for:.milliseconds(100))
        }
        fail("commit did not finish")
    }
    private final class PracticeWindow:NSWindow {
        var leaked = 0
        override func sendEvent(_ event:NSEvent) {
            if event.type == .keyDown {leaked += 1;return}
            super.sendEvent(event)
        }
    }
    private static func verifyPractice(_ main:NSWindow) async throws {
        let sheet = PracticeWindow(contentRect:NSRect(x:0,y:0,width:470,height:420),
                                   styleMask:[.titled],backing:.buffered,defer:false)
        sheet.isReleasedWhenClosed = false
        var seen:[String] = []
        sheet.contentView = NSHostingView(rootView:TourPractice(hold:13,toggle:false,observed:{seen.append($0 ?? "?")}))
        main.makeKeyAndOrderFront(nil)
        main.beginSheet(sheet,completionHandler:nil)
        defer {main.endSheet(sheet);sheet.orderOut(nil)}
        try await Task.sleep(for:.milliseconds(400))
        guard sheet.isKeyWindow,NSApp.isActive else {fail("practice sheet not active")}
        func press(_ code:UInt16,_ key:String,_ flags:NSEvent.ModifierFlags,_ repeated:Bool = false) {
            guard let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:sheet.windowNumber,
                context:nil,characters:key,charactersIgnoringModifiers:key,isARepeat:repeated,keyCode:code)
            else {fail("practice event")}
            NSApp.sendEvent(event)
        }
        press(105,String(UnicodeScalar(NSF13FunctionKey)!),.function)
        press(40,"K",[.command,.shift])
        press(11,"B",[.command,.shift])
        press(36,"\r",[.command,.shift])
        press(14,"e",[.command,.control])
        press(14,"E",[.command,.shift])
        press(36,"\r",.command)
        press(36,"\r",[.command,.control])
        press(36,"\r",[.command,.control],true)
        press(53,"\u{1b}",[])
        press(14,"e",[.option,.command])
        try await Task.sleep(for:.milliseconds(150))
        guard seen == ["Top","Side ＋ Top","Tall ＋ Top","Short ＋ Top","C1","Side ＋ C1","Tall ＋ C1","Short ＋ C1","C2","?"],
              sheet.leaked == 0,main.attachedSheet === sheet else {fail("practice dispatch or isolation")}
        sheet.contentView = NSView()
        try await Task.sleep(for:.milliseconds(100))
        press(14,"e",[])
        guard sheet.leaked == 1,seen.count == 10 else {fail("practice monitor retained")}
        print("PASS AppKit / TourBox sheet / 9 mappings / repeat / unknown / Esc / no leaked actions / monitor detached")
    }
    static func verifyRecordingKeys() async throws {
        guard let main = NSApp.windows.first(where:{$0.title == "Takt"}) else {fail("missing main window")}
        let defaults = UserDefaults.standard
        let oldKey = defaults.object(forKey:HoldKey.preference)
        let oldMode = defaults.object(forKey:HoldKey.togglePreference)
        defer {
            defaults.set(oldKey,forKey:HoldKey.preference)
            defaults.set(oldMode,forKey:HoldKey.togglePreference)
            main.makeKeyAndOrderFront(nil)
        }
        for toggle in [false,true] {
            defaults.set(13,forKey:HoldKey.preference)
            defaults.set(toggle,forKey:HoldKey.togglePreference)
            var events:[String] = []
            let input = HoldInput(active:false,ready:true,start:{events.append("start")},
                                  finish:{events.append("finish")},cancel:{events.append("cancel")})
            let window = NSWindow(contentRect:NSRect(x:0,y:0,width:320,height:80),
                                  styleMask:[.titled],backing:.buffered,defer:false)
            window.title = "Takt · 録音キーの検証（マイク不使用）"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView:Text("F13").frame(width:320,height:80).background(input))
            window.center()
            NSApp.activate(ignoringOtherApps:true)
            window.makeKeyAndOrderFront(nil)
            defer {window.close()}
            try await Task.sleep(for:.milliseconds(250))
            for _ in 0..<40 {
                if window.isKeyWindow && NSApp.isActive {break}
                if NSApp.isActive {window.makeKeyAndOrderFront(nil)}
                try await Task.sleep(for:.milliseconds(50))
            }
            guard window.isKeyWindow,NSApp.isActive else {fail("recording test not key, active=\(NSApp.isActive) key=\(window.isKeyWindow)")}
            func send(_ down:Bool,_ repeated:Bool = false) {
                let chars = String(UnicodeScalar(NSF13FunctionKey)!)
                guard let event = NSEvent.keyEvent(with:down ? .keyDown:.keyUp,location:.zero,
                    modifierFlags:[.function],timestamp:ProcessInfo.processInfo.systemUptime,
                    windowNumber:window.windowNumber,context:nil,characters:chars,charactersIgnoringModifiers:chars,
                    isARepeat:repeated,keyCode:105) else {fail("F13 event")}
                NSApp.sendEvent(event)
            }
            send(true)
            send(true,true)
            guard events == ["start"] else {fail("recording start or repeat: "+String(describing:events))}
            send(false)
            if toggle {
                guard events == ["start"] else {fail("toggle ended on release")}
                send(true)
                send(false)
            }
            guard events == ["start","finish"] else {fail("recording finish")}
            send(true)
            main.makeKeyAndOrderFront(nil)
            try await Task.sleep(for:.milliseconds(180))
            guard events == ["start","finish","start","cancel"] else {fail("recording focus loss")}
        }
        for cancel in [false,true] {
            var listening = true
            var message = "変更内容"
            let speech = Dictation()
            speech.transcript = "コミットして"
            speech.complete("確定",final:true)
            let controls = CommitVoiceControls(speech:speech,listening:Binding(get:{listening},set:{listening=$0}),
                message:Binding(get:{message},set:{message=$0}),attempted:false)
            let window = NSWindow(contentRect:NSRect(x:0,y:0,width:450,height:110),
                                  styleMask:[.titled],backing:.buffered,defer:false)
            window.title = "Takt · メッセージ反映の検証"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView:controls.padding())
            window.center()
            window.makeKeyAndOrderFront(nil)
            defer {window.close()}
            try await Task.sleep(for:.milliseconds(250))
            let chars = cancel ? "\u{1b}":"e"
            guard let key = NSEvent.keyEvent(with:.keyDown,location:.zero,
                modifierFlags:cancel ? []:[.control,.command],timestamp:ProcessInfo.processInfo.systemUptime,
                windowNumber:window.windowNumber,context:nil,characters:chars,charactersIgnoringModifiers:chars,
                isARepeat:false,keyCode:cancel ? 53:14),
                window.performKeyEquivalent(with:key) else {fail("commit voice shortcut dispatch")}
            try await Task.sleep(for:.milliseconds(150))
            guard !listening,speech.transcript.isEmpty,message == (cancel ? "変更内容":"変更内容\nコミットして")
                else {fail("commit transcript action")}
        }
        print("PASS AppKit / commit transcript / control-command-E / escape / draft only")
        try await verifyPractice(main)
        print("PASS AppKit / F13 / hold and toggle / repeated key down / focus loss / no microphone")
    }
    #endif
    static func terminalKey(_ key:String,_ code:UInt16) async {
        guard let window = NSApp.windows.first(where:{$0.title == "Takt"}),window.attachedSheet == nil,
              let event = NSEvent.keyEvent(with:.keyDown,location:.zero,
                modifierFlags:key == "f" ? [.control,.option,.command]:[.control,.command],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
                context:nil,characters:key,charactersIgnoringModifiers:key,isARepeat:false,keyCode:code),
              window.performKeyEquivalent(with:event) else {fail("terminal shortcut "+key)}
        try? await Task.sleep(for:.milliseconds(180))
    }
    static func selectTerminalText() {
        func find(_ view:NSView)->NSTextView? {
            if let text = view as? NSTextView,text.string == "Fixture: queue failed" {return text}
            for child in view.subviews {if let found = find(child) {return found}}
            return nil
        }
        guard let content = NSApp.windows.first(where:{$0.title == "Takt"})?.contentView,
              let text = find(content) else {fail("terminal reader")}
        text.setSelectedRange(NSRange(location:9,length:12))
    }
    static func confirmationSheet(cancel:Bool,inspect:Bool,staleEdit:Bool = false,diagram:Bool = false) async {
        guard phase == (staleEdit ? "edit":"changed"),let window = NSApp.windows.first(where:{$0.title == "Takt"}) else {fail("confirmation window")}
        for _ in 0..<40 {
            if window.attachedSheet != nil {break}
            try? await Task.sleep(for:.milliseconds(80))
        }
        try? await Task.sleep(for:.milliseconds(350))
        guard let sheet = window.attachedSheet else {fail("Pi sheet")}
        func press(_ key:String,_ code:UInt16,wait:Bool = false) async {
            for _ in 0..<(wait ? 100:1) {
                guard window.attachedSheet === sheet,let event = NSEvent.keyEvent(with:.keyDown,location:.zero,
                    modifierFlags:code == 53 ? []:[.control,.command],timestamp:ProcessInfo.processInfo.systemUptime,
                    windowNumber:sheet.windowNumber,context:nil,characters:key,charactersIgnoringModifiers:key,
                    isARepeat:false,keyCode:code) else {fail("Pi sheet closed")}
                if sheet.performKeyEquivalent(with:event) {
                    try? await Task.sleep(for:.milliseconds(220))
                    return
                }
                try? await Task.sleep(for:.milliseconds(80))
            }
            fail("Pi shortcut "+String(code))
        }
        if diagram {
            func outgoing(_ view:NSView?)->String? {
                if let marker = view as? OutgoingProbe.Marker {return marker.text}
                for child in view?.subviews ?? [] {if let found = outgoing(child) {return found}}
                return nil
            }
            func review(_ view:NSView?)->ReviewPageProbe.Marker? {
                if let marker = view as? ReviewPageProbe.Marker {return marker}
                for child in view?.subviews ?? [] {if let found = review(child) {return found}}
                return nil
            }
            let marker = "変更前は空のキューでも上書きしていました。"
            guard let initial = outgoing(sheet.contentView),initial.hasSuffix("図にして"),!initial.contains(marker) else {fail("unexpected history")}
            await press("p",35)
            guard let attached = outgoing(sheet.contentView),attached.contains(marker),attached.hasSuffix("図にして") else {fail("missing answer")}
            await press("j",38)
            guard let tab = review(sheet.contentView) else {fail("missing review marker")}
            guard tab.isHistory else {fail("page draft "+String(tab.isDraft)+" attachment "+String(tab.history?.count ?? -1))}
            guard let body = tab.history,body.contains(marker),attached.contains(body),!body.contains("name: takt-artifact")
            else {fail("history tab")}
            await press("p",35)
            guard let cleared = review(sheet.contentView),cleared.isDraft,cleared.history == nil else {fail("history tab not cleared")}
            print("PASS attachment review / history only / return to draft")
            guard outgoing(sheet.contentView) == initial else {fail("history not removed")}
        }
        if inspect {
            for _ in 0..<3 {await press("j",38)}
            await press("i",34)
            await press("u",32,wait:true)
            guard window.attachedSheet === sheet,
                  !FileManager.default.fileExists(atPath:directory.appendingPathComponent("fixture-invocations").path)
            else {fail("model selection sent a question")}
        }
        if cancel {await press("\u{1b}",53)} else {await press("\r",36)}
        if inspect || staleEdit {
            for _ in 0..<80 {
                if sheet.attachedSheet != nil {break}
                try? await Task.sleep(for:.milliseconds(80))
            }
            try? await Task.sleep(for:.milliseconds(300))
            guard let warning = sheet.attachedSheet else {fail("missing stale source review")}
            func key(_ cancel:Bool)->Bool {
                let text = cancel ? "\u{1b}":"\r"
                guard let event = NSEvent.keyEvent(with:.keyDown,location:.zero,
                    modifierFlags:cancel ? []:[.control,.option,.command],timestamp:ProcessInfo.processInfo.systemUptime,
                    windowNumber:warning.windowNumber,context:nil,characters:text,charactersIgnoringModifiers:text,
                    isARepeat:false,keyCode:cancel ? 53:36) else {fail("stale event")}
                return warning.performKeyEquivalent(with:event)
            }
            if staleEdit {
                guard !key(false),let event = NSEvent.keyEvent(with:.keyDown,location:.zero,
                    modifierFlags:[.control,.command],timestamp:ProcessInfo.processInfo.systemUptime,
                    windowNumber:warning.windowNumber,context:nil,characters:"o",charactersIgnoringModifiers:"o",
                    isARepeat:false,keyCode:31),warning.performKeyEquivalent(with:event) else {fail("stale edit review")}
            } else {
                guard !FileManager.default.fileExists(atPath:directory.appendingPathComponent("fixture-invocations").path),
                      key(false) else {fail("explicit stale snapshot consent")}
                print("PASS stale read-only source / waited for separate confirmation")
            }
        }
        for _ in 0..<30 {
            if window.attachedSheet == nil {break}
            try? await Task.sleep(for:.milliseconds(80))
        }
        guard window.attachedSheet == nil else {fail("Pi sheet remained open")}
        if !staleEdit {print("PASS Pi confirmation sheet",cancel ? "cancel":inspect ? "inspect / select / explicit send":"previous model / explicit send")}
    }
    static func createSession(cancel:Bool,choice:Int = 2) async {
        let name = choice == 3 ? "Piの確認":choice == 1 ? "メモの確認":"編集の確認"
        await submitSheet(name,cancel:cancel,choice:choice)
    }
    static func submitSheet(_ text:String,cancel:Bool = false,choice:Int? = nil) async {
        guard let window = NSApp.windows.first(where:{$0.title == "Takt"}) else {fail("session window")}
        for _ in 0..<30 {
            if window.attachedSheet != nil {break}
            try? await Task.sleep(for:.milliseconds(80))
        }
        try? await Task.sleep(for:.milliseconds(300))
        guard let sheet = window.attachedSheet,let content = sheet.contentView else {fail("session sheet")}
        func field(_ view:NSView)->NSTextField? {
            if let f = view as? NSTextField,f.isEditable {return f}
            for child in view.subviews {if let result = field(child) {return result}}
            return nil
        }
        guard let name = field(content),sheet.makeFirstResponder(name),
              let editor = name.currentEditor() as? NSTextView else {fail("session name")}
        editor.insertText(text,replacementRange:NSRange(location:0,length:0))
        try? await Task.sleep(for:.milliseconds(180))
        func press(_ key:String,_ code:UInt16,_ flags:NSEvent.ModifierFlags = [],in panel:NSWindow? = nil) async {
            let receiver = panel ?? sheet
            guard let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:receiver.windowNumber,context:nil,
                characters:key,charactersIgnoringModifiers:key,isARepeat:false,keyCode:code),
                receiver.performKeyEquivalent(with:event) else {fail("sheet shortcut "+String(code))}
            try? await Task.sleep(for:.milliseconds(130))
        }
        if let choice {
            if choice == 1 {await press("2",19,[.option,.command])}
            await press(String(choice),UInt16([18,19,20][choice-1]),[.option,.command])
        }
        if cancel {await press("\u{1b}",53)} else {await press("\r",36)}
        try? await Task.sleep(for:.milliseconds(260))
        let opensReview = !cancel && ["ステージして","コミットして"].contains(text)
        guard window.attachedSheet == nil || (opensReview && window.attachedSheet !== sheet) else {fail("session sheet remained open")}
    }
    static func partialShortcut(_ code:UInt16) async {
        guard let window = NSApp.windows.first(where:{$0.title == "Takt"}) else {fail("partial window")}
        for _ in 0..<30 {
            if window.attachedSheet != nil {break}
            try? await Task.sleep(for:.milliseconds(80))
        }
        try? await Task.sleep(for:.milliseconds(300))
        let key = code == 53 ? "\u{1b}":"b"
        guard let sheet = window.attachedSheet,let event = NSEvent.keyEvent(with:.keyDown,location:.zero,
              modifierFlags:code == 53 ? []:[.command,.shift],timestamp:ProcessInfo.processInfo.systemUptime,
              windowNumber:sheet.windowNumber,context:nil,characters:key,charactersIgnoringModifiers:key,
              isARepeat:false,keyCode:code),sheet.performKeyEquivalent(with:event) else {fail("partial shortcut "+String(code))}
        try? await Task.sleep(for:.milliseconds(400))
        guard window.attachedSheet == nil else {fail("partial sheet remained open")}
    }
    static func verifyPartialFork(_ history:History,composer:ComposerDraft) {
        guard history.branches.count == 3,let parent = history.parent,parent.title == "表示の確認",
              history.current?.fork == history.messages.last?.id,history.messages.last?.body == "中断テスト",
              history.recipient == .pi,history.saved == composer,composer.text.isEmpty,
              composer.tray.items.count == 1,let item = composer.tray.items.first,!item.pinned,
              item.text.contains("未確定の回答"),item.text.hasSuffix("中断前の回答") else {fail("partial fork result")}
        print("PASS partial fork / original question / separate quoted draft / Pi",phase)
        fflush(nil)
    }
    static func verifyRun(_ history:History,run:RunRecord,interrupt:Bool) {
        guard history.runs.count == (interrupt ? 3:2),history.recipient == .pi,
              history.messages.filter({$0.role == "instruction"}).map(\.body) == ["変更前の挙動も確認して"] else {
            fail("duplicate run or instruction")
        }
        if interrupt {
            guard run.outcome == "cancelled",run.draft == "中断前の回答",
                  history.messages.last?.role == "status" else {fail("cancelled checkpoint")}
            print("PASS app / live Takt Server / cancel / partial checkpoint / no duplicate")
        } else {
            guard run.outcome == "completed",history.messages.last?.role == "Pi",
                  history.messages.last?.body.hasSuffix("変更前は空のキューでも上書きしていました。") == true,
                  history.saved?.tray.items.count == 1,history.saved?.tray.items.first?.pinned == true
            else {fail("completion or pinned source")}
            print("PASS app / live Takt Server / fixture Pi stream / steer / saved response")
        }
        fflush(nil)
    }
    static func reviewSheet(_ mode:String,file:URL) async throws {
        guard phase == "edit",let window = NSApp.windows.first(where:{$0.title == "Takt"}),
              let sheet = window.attachedSheet,let view = sheet.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else {fail("review window")}
        func record(_ label:String) throws {
            view.cacheDisplay(in:view.bounds,to:bitmap)
            guard let context = NSGraphicsContext(bitmapImageRep:bitmap) else {fail("sheet drawing")}
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            NSColor.white.setFill()
            NSRect(origin:.zero,size:NSSize(width:bitmap.pixelsWide,height:bitmap.pixelsHigh)).fill(using:.destinationOver)
            NSGraphicsContext.restoreGraphicsState()
            try bitmap.representation(using:.png,properties:[:])!.write(to:directory.appendingPathComponent("sheet-"+label+".png"))
        }
        try record(mode)
        func press(_ key:String,_ code:UInt16,required:Bool = true) {
            guard window.attachedSheet === sheet,let event = NSEvent.keyEvent(with:.keyDown,location:.zero,
                modifierFlags:code == 53 ? []:[.control,.shift,.command],timestamp:ProcessInfo.processInfo.systemUptime,
                windowNumber:sheet.windowNumber,context:nil,characters:key,charactersIgnoringModifiers:key,isARepeat:false,keyCode:code),
                sheet.performKeyEquivalent(with:event) || !required else {fail("sheet shortcut "+String(code))}
        }
        press("\r",36,required:false)
        try await Task.sleep(for:.milliseconds(250))
        guard window.attachedSheet === sheet,try String(contentsOf:file,encoding:.utf8) == "let number = 7\n" else {
            fail("unchecked approval")
        }
        if mode == "reject" {press("\u{1b}",53);return}
        press("e",14)
        try await Task.sleep(for:.milliseconds(180))
        try record(mode+"-checked")
        if mode == "stale" {try "let number = 9\n".write(to:file,atomically:true,encoding:.utf8)}
        press("\r",36)
    }
    static func capture(_ name:String) {
        guard let view = NSApp.windows.first(where:{$0.title == "Takt"})?.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else {fail("window")}
        if phase == "changed" {
            guard view.bounds.width <= 910,view.bounds.height <= 550 else {fail("compact size")}
        }
        view.cacheDisplay(in:view.bounds,to:bitmap)
        do {try bitmap.representation(using:.png,properties:[:])!.write(to:directory.appendingPathComponent(name+".png"))}
        catch {fail("capture")}
    }
}
#endif
