import SwiftUI
import AppKit

private typealias ViewState<Value> = SwiftUI.State<Value>
private struct OperationFocusKey:FocusedValueKey {typealias Value = ()->Void}
private struct NavigationKey:FocusedValueKey {
    typealias Value = (TaktIntent)->Void
}
private extension FocusedValues {
    var operationFocus:OperationFocusKey.Value? {
        get {self[OperationFocusKey.self]}
        set {self[OperationFocusKey.self] = newValue}
    }
    var taktNavigation:NavigationKey.Value? {
        get {self[NavigationKey.self]}
        set {self[NavigationKey.self] = newValue}
    }
}

private struct NavigationCommands:Commands {
    @FocusedValue(\.operationFocus) private var focusOperations
    @FocusedValue(\.taktNavigation) private var move
    private func pair(_ previous:TaktIntent,_ next:TaktIntent,_ modifiers:EventModifiers) -> some View {
        Group {
            Button(previous.title){move?(previous)}.keyboardShortcut(.upArrow,modifiers:modifiers)
            Button(next.title){move?(next)}.keyboardShortcut(.downArrow,modifiers:modifiers)
        }.disabled(move == nil)
    }
    var body:some Commands {
        CommandMenu("会話") {
            Button("操作入力に移動"){focusOperations?()}.keyboardShortcut("k").disabled(focusOperations == nil)
            Button("音声操作の入力に移動"){focusOperations?()}.keyboardShortcut("k",modifiers:[.shift,.command]).disabled(focusOperations == nil)
            Button("宛先をメモに変更"){move?(.toMemo)}.keyboardShortcut("1",modifiers:[.option,.command]).disabled(move == nil)
            Button("宛先を Codex に変更"){move?(.toCodex)}.keyboardShortcut("2",modifiers:[.option,.command]).disabled(move == nil)
            Button("宛先を Pi に変更"){move?(.toPi)}.keyboardShortcut("3",modifiers:[.option,.command]).disabled(move == nil)
            Divider()
            Button(TaktIntent.showReferences.title){move?(.showReferences)}
                .keyboardShortcut("e",modifiers:[.control,.option,.command]).disabled(move == nil)
            Button(TaktIntent.replaceCitation.title){move?(.replaceCitation)}
                .keyboardShortcut("e",modifiers:[.control,.shift,.command]).disabled(move == nil)
            Button("選択範囲を固定"){move?(.pinSelection)}.keyboardShortcut("e",modifiers:[.control,.command]).disabled(move == nil)
        }
        CommandMenu("移動") {
            pair(.previousBranch,.nextBranch,[.option,.command])
            Button(TaktIntent.revealBranch.title){move?(.revealBranch)}
                .keyboardShortcut("b",modifiers:[.option,.command]).disabled(move == nil)
            Button(TaktIntent.foldBranch.title){move?(.foldBranch)}
                .keyboardShortcut("b",modifiers:[.shift,.option,.command]).disabled(move == nil)
            Button(TaktIntent.returnToChild.title){move?(.returnToChild)}
                .keyboardShortcut(.rightArrow,modifiers:[.option,.command]).disabled(move == nil)
            Button(TaktIntent.mainBranch.title){move?(.mainBranch)}
                .keyboardShortcut(.leftArrow,modifiers:[.shift,.option,.command]).disabled(move == nil)
            Divider()
            pair(.previousDiffLine,.nextDiffLine,[.control,.option,.command])
            pair(.extendDiffUp,.extendDiffDown,[.control,.option,.command,.shift])
            Button(TaktIntent.selectHead.title){move?(.selectHead)}
                .keyboardShortcut(.leftArrow,modifiers:[.control,.option,.command]).disabled(move == nil)
            Button(TaktIntent.selectWorktree.title){move?(.selectWorktree)}
                .keyboardShortcut(.rightArrow,modifiers:[.control,.option,.command]).disabled(move == nil)
            Divider()
            pair(.previousFile,.nextFile,[.shift,.option,.command])
            Button(TaktIntent.conflictDiff.title){move?(.conflictDiff)}
                .keyboardShortcut("d",modifiers:[.control,.option,.command]).disabled(move == nil)
            Divider()
            pair(.previousSession,.nextSession,[.control,.command])
        }
    }
}

#if !RENDER_TEST
@main struct Takt: App {
    #if APP_RESTART_TEST
    init() {
        UserDefaults.standard.register(defaults:["takt.demo.v03":false])
        let timeout:Double = RestartFixture.phase == "edit" ? 60 : 30
        DispatchQueue.main.asyncAfter(deadline:.now()+timeout) {
            guard !RestartFixture.editsStarted else {return}
            RestartFixture.fail("startup timeout, windows "+String(NSApp.windows.count))
        }
    }
    #endif
    #if TAKT_WHISPER && !APP_RESTART_TEST
    @AppStorage(WarmMic.preference) private var keepOpen = false
    @AppStorage(Microphone.preference) private var inputUID = ""
    @AppStorage(VoiceEngine.preference) private var voiceEngine = VoiceEngine.whisper
    #endif
    @AppStorage("takt.zoomSteps") var zoom = 0
    var body: some Scene {
        Window("Takt", id: "workspace") {
            WorkspaceView().frame(minWidth: 680, minHeight: 500)
                #if TAKT_WHISPER && !APP_RESTART_TEST
                .task(id:[String(keepOpen),inputUID,voiceEngine]) {
                    WarmMic.shared.disconnect()
                    if keepOpen && voiceEngine == VoiceEngine.whisper {await WarmMic.shared.maintain()}
                }
                .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)) {_ in
                    WarmMic.shared.disconnect()
                }
                #endif
                #if APP_RESTART_TEST
                .preferredColorScheme(RestartFixture.phase == "changed" ? .dark : .light)
                #endif
        }.defaultSize(width: 1100, height: 745).windowStyle(.hiddenTitleBar)
        .commands {
            NavigationCommands()
            CommandMenu("文字サイズ") {
                Button("大きくする"){zoom=min(5,zoom+1)}.keyboardShortcut("+")
                Button("小さくする"){zoom=max(-2,zoom-1)}.keyboardShortcut("-")
                Button("システム標準に戻す"){zoom=0}.keyboardShortcut("0")
            }
        }
    }
}

#endif
struct WorkspaceView: View {
    #if RENDER_TEST
    @ViewState private var workspace = ""
    var testNavigation:((@escaping (TaktIntent)->Bool)->Void)?
    var startupResult:((String,Int,Bool,String)->Void)?
    init(testOffset:Int? = nil,testDrawer:Bool = false,testOutput:Bool = false,offlineStore:Notebook? = nil,testRex:Rex? = nil,startupResult:((String,Int,Bool,String)->Void)? = nil) {
        self.testOffset = testOffset
        _drawer = ViewState(initialValue:testDrawer)
        _showOutput = ViewState(initialValue:testOutput)
        self.startupResult = startupResult
        self.notebook = offlineStore ?? Notebook(url:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        _demo = ViewState(initialValue:offlineStore == nil)
        _rex = ViewState(initialValue:testRex ?? Rex { _ in throw Failure("Takt Server 未接続") })
    }
    #else
    @AppStorage("workspace") private var workspace = ""
    #endif
    @ViewState private var snapshot: Snapshot?
    @ViewState private var wake = WakeState.ready
    @ViewState private var wakeFailure = ""

    private struct TreeRow: Identifiable {
        let url: URL
        let depth: Int
        let isFile: Bool
        var id: String { url.path }
    }
    @AppStorage("showFileTree") private var filesVisible = true
    @ViewState private var listing: [String:[Entry]] = [:]
    @ViewState private var expanded: Set<String> = []
    @ViewState private var fileURL: URL?
    @ViewState private var showingDiff = false
    @ViewState private var changes = ""
    @ViewState private var changedFiles:[GitChange] = []
    @ViewState private var changesOnly = true
    @ViewState private var statusError = ""
    @ViewState private var comparison = [PatchRow]()
    private var shownText: String { showingDiff ? changes : bodyText }
    @ViewState private var bodyText = ""
    @ViewState private var filename = ""
    @ViewState private var selection: TextSelection?
    @ViewState private var readerOffset = CGPoint.zero
    @ViewState private var readerSession = ""
    @ViewState private var readerRevision = UUID()
    @ViewState private var tray = ContextTray()
    private var quote:String {tray.text}
    @ViewState private var draft = ""
    @ViewState private var destination = PanelDestination.session
    @ViewState private var operationDraft = ""
    @ViewState private var spokenOperation:String?
    @AppStorage("jev.enabled") private var jevEnabled = false
    private var operating:Bool {destination == .takt && running == nil}
    private func toggleDestination() {
        guard !recordingLocked,(!busy || operating) else {return}
        reviewingOperation=false
        destination = destination.toggled
        composerSelection = nil
        composerFocused = true
    }
    private var panelTarget:VoiceTarget {
        guard operating else {return voiceTarget}
        return VoiceTarget(session:voiceTarget.session,branch:voiceTarget.branch,head:voiceTarget.head,
            agent:"Takt",file:"",quote:"",draft:operationDraft,scope:referenceScope,tray:ContextTray())
    }
    private var operation:OperationRequest? {
        destination.operation(operationDraft,spoken:spokenOperation == operationDraft)
    }
    private func submitOperation() {
        guard !recordingLocked,!wake.paused,!busy,
              !operationDraft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              let request = operation else {return}
        if reviewingOperation {confirmTick += 1;return}
        switch request.intent {
        case .files,.hideFiles,.code,.diff,.settings,.preview,.diagram:
            execute(request.intent,"")
            operationDraft = ""
            spokenOperation = nil
        default:
            reviewingOperation=true
        }
    }
    private func receivePanelSpeech(_ target:VoiceTarget,_ result:DictationResult,_ context:SpokenReferences?) {
        guard target == panelTarget else {return}
        if operating {
            guard result.issue == nil else {issue = result.issue ?? "";return}
            guard let updated = try? target.appending(result.text,to:panelTarget) else {return}
            operationDraft = updated
            spokenOperation = target.draft.isEmpty || spokenOperation == target.draft ? updated:nil
            // Never auto-submit a pre-existing typed draft to an external model.
            reviewingOperation = spokenOperation != nil && !busy && !wake.paused
            issue = ""
        } else {
            transcribed(target,result,context)
        }
        if result.issue == nil && target.scope == referenceScope {followDictation()}
    }
    private var destinationPicker:some View {
        Picker("送信先",selection:Binding(get:{operating ? PanelDestination.takt:.session},set:{if $0 != destination {toggleDestination()}})) {
            Text("セッション").tag(PanelDestination.session)
            Text("Takt 操作").tag(PanelDestination.takt)
        }.pickerStyle(.segmented).labelsHidden().fixedSize()
            .disabled(recordingLocked || (busy && !operating)).help("右⌘長押しは共通です。送信先ごとに下書きを保持します。")
    }
    @ViewState private var reviewingOperation = false
    @ViewState private var confirmTick = 0
    private var operationControls:some View {
        Group {
            if reviewingOperation && !recordingLocked {commandPanel}
            else {operationFooter}
        }
        .onChange(of:referenceScope){_,_ in reviewingOperation=false}
        .onChange(of:recordingLocked){_,locked in if locked {reviewingOperation=false}}
        .onDisappear {reviewingOperation=false}
    }
    private var operationFooter:some View {
        let external = operation?.intent == .unknown && jevEnabled
        return HStack {
            Text(external ? (operationDraft.isEmpty ? "音声確定で Jev 判定":"指示文のみ Jev へ"):"Takt 内の操作")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            Button(external ? "Jev で判定":"操作する"){submitOperation()}
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                .keyboardShortcut(.return,modifiers:.command)
                .disabled(recordingLocked || busy || operationDraft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
        }
    }
    @ViewState private var history = History()
    @ViewState private var drafts: [String:(String,ContextTray)] = [:]
    @ViewState private var goingBack = false
    @ViewState private var mergeSource:MergeSnapshot?
    @ViewState private var commitTarget:CommitTarget?
    @ViewState private var quoting:MessageExcerpt?
    @ViewState private var forkPoint:Message?
    @ViewState private var branchPurpose:BranchPurpose = .ask
    @ViewState private var branchTitle = ""
    @ViewState private var busy = false
    @ViewState private var issue = ""
    @ViewState private var connectionIssue:String?
    @ViewState private var sidebar = true
    @ViewState private var compactWindow = false
    @ViewState private var drawer = false
    @ViewState private var showOutput = false
    private func focusOutput(_ enabled:Bool) {
        showOutput = enabled
        drawer = false
    }
    @ViewState private var rex = Rex()
    #if RENDER_TEST
    private let notebook:Notebook
    #elseif APP_RESTART_TEST
    private let notebook = RestartFixture.store
    #else
    private let notebook = Notebook(url: URL.applicationSupportDirectory.appendingPathComponent("Takt/takt.sqlite"))
    #endif
    @Environment(\.colorScheme) private var scheme
    @AppStorage("takt.color") private var colorIndex = 0
    @AppStorage("takt.gloss") private var shine = 0.45
    @AppStorage("takt.codeSize") private var fixedSize = 13.0
    @AppStorage("takt.followText") private var followText = true
    @AppStorage("takt.zoomSteps") private var steps = 0
    @ViewState private var base = NSFont.preferredFont(forTextStyle:.body).pointSize
    var testOffset: Int? = nil
    private var bodySize: Double { max(11,base + Double(testOffset ?? steps)) }
    private var codeSize: Double { followText ? bodySize : fixedSize }
    @ViewState private var setup = false
    @ViewState private var guideOnLoad = false
    @ViewState private var chosen:SetupTarget?
    @ViewState private var preferences = false
    @ViewState private var machineOpen = true
    private var palette: [Color] {
        [scheme == .dark ? Color(red:0.57,green:0.67,blue:1) : Color(red:0.19,green:0.365,blue:0.83),
         .blue,.teal,.orange,.pink]
    }
    private var accent: Color { palette[palette.indices.contains(colorIndex) ? colorIndex : 0] }
    @ViewState private var remoteHosts:[RexHost] = []
    @ViewState private var remotePicker:RexHost?
    @ViewState private var proposal:Alternative?
    private var root: URL { history.alternative?.destination ?? URL(fileURLWithPath:library.remote?.path ?? workspace,isDirectory:true) }
    private var machine:String {library.remote.map{"Remote · "+$0.label} ?? "この Mac"}
    private func entries(_ dir:URL,block:String) async throws -> [Entry] {
        if let remote = library.remote {return try await rex.remoteList(dir,folder:remote,block:block)}
        guard workspace.hasPrefix("/") else {throw Failure("ローカルパスを確認できません。")}
        return try await rex.list(dir,root:root,block:block)
    }
    private var selected: String {
        guard case .selection(let r) = selection?.indices, !r.isEmpty else { return "" }
        return String(shownText[r])
    }
    private var recipient:String {history.recipient?.rawValue ?? "メモ"}
    private func chooseRecipient(_ name:String) {
        guard let current = history.current,!busy,!recordingLocked,
              name == "メモ" || Harness(rawValue:name) != nil,recipient != name else {return}
        perform(.navigate(.recipient(current,history.recipient,Harness(rawValue:name))))
    }
    @ViewState private var pending: Question?
    @ViewState private var pendingSource:(QuoteSource,ReferenceScope)?
    @ViewState private var running: Task<Void,Never>?
    @ViewState private var activeLedger:RunLedger?
    @ViewState private var partial = ""
    @ViewState private var executionLog = ExecutionLog()
    @ViewState private var pendingEditRefresh:ReferenceScope?
    @ViewState private var terminalPin:String?
    @AppStorage("terminal.expanded") private var terminalExpanded = true
    @ViewState private var terminalRunID = ""
    @ViewState private var pendingJump:ConversationJump?
    private var conversationJump:ConversationJump? {
        pendingJump?.scoped(session:library.current?.id,branch:history.current?.id)
    }
    private var commandDestination:((String)->Void)? {
        guard !recordingLocked,!wake.paused else {return nil}
        return { id in revealCommand(id) }
    }
    private func revealCommand(_ id:String) {
        guard !recordingLocked,!wake.paused,let session = library.current,let branch = history.current,
              let question = history.terminalQuestion(runID:id) else {
            issue = "この分岐で実行元の依頼を確認できません。"
            return
        }
        wide = false
        focusOutput(false)
        pendingJump = ConversationJump(message:question,session:session.id,branch:branch.id)
    }
    @ViewState private var terminalReference:ContextTray.Item?

    @FocusState private var composerFocused:Bool
    @ViewState private var composerSelection:TextSelection?
    @ViewState private var voicePreview = ""
    private func followDictation() {
        let text = composerText.wrappedValue
        guard !text.isEmpty else {return}
        composerFocused = true
        composerSelection = TextSelection(insertionPoint:text.endIndex)
        // Wrapped text is laid out after the binding update. Reveal the caret
        // only in the active composer, never in a code view or another field.
        DispatchQueue.main.async {
            guard composerFocused,composerText.wrappedValue == text,
                  let editor = NSApp.keyWindow?.firstResponder as? NSTextView,
                  !editor.hasMarkedText(),editor.string == text else {return}
            let end = NSRange(location:editor.string.utf16.count,length:0)
            editor.setSelectedRange(end)
            editor.scrollRangeToVisible(end)
        }
    }
    private var composerText:Binding<String> {
        Binding(get:{
            let base = operating ? operationDraft:draft
            guard recordingLocked,!voicePreview.isEmpty else {return base}
            let current = panelTarget
            return (try? current.appending(voicePreview,to:current)) ?? base
        },set:{value in
            guard !recordingLocked else {return}
            if operating {
                if value != operationDraft {spokenOperation=nil;reviewingOperation=false}
                operationDraft=value
            } else {draft=value}
        })
    }
    @ViewState private var recordingLocked = false
    @ViewState private var recoveredSpeech = ""
    @ViewState private var recoveredTarget:VoiceTarget?
    private var voiceTarget:VoiceTarget {
        VoiceTarget(session:library.current?.id ?? "",branch:history.current?.id ?? "",
            head:history.current?.head ?? "",agent:recipient,file:filename+(showingDiff ? ":diff":":code"),quote:quote,draft:draft,scope:referenceScope,tray:tray,readerRevision:readerRevision)
    }
    private var feedback:VoiceFeedback {
        .conversation(running:running != nil,accepted:executionLog.accepted && (running != nil || (draft.isEmpty && !recordingLocked && pending == nil)),
                      approval:reviews.current != nil || pending != nil || libraryPrompt != nil || reviewingMerge,
                      error:!issue.isEmpty)
    }
    @ViewState private var recentReferences = RecentReferences()
    @ViewState private var referenceChoice:ReferenceChoice?
    private var referenceScope:ReferenceScope {
        ReferenceScope(session:library.current?.id ?? "",branch:history.current?.id ?? "",
                       host:snapshot?.host ?? "",root:root.path,rexSession:snapshot?.session ?? "",block:snapshot?.block ?? "")
    }
    @ViewState private var diagramPointer:DiagramPointer?
    @ViewState private var previewPointer:PreviewPointer?
    private var selectedReference:ContextTray.Item? {
        if !wide,visualPage == 3 {return previewPointer?.resolve(visuals[3])}
        if !wide,visualPage == 2 {return diagramPointer?.resolve(visuals[2])}
        guard !wide,visualPage == 0,!filename.isEmpty,
              case .selection(let range) = selection?.indices,!range.isEmpty else {return nil}
        let pair = showingDiff ? PatchSelection.unifiedRows(path:filename,text:shownText,range:range,rows:comparison):nil
        return .init(text:pair?.text ?? CodeQuote.make(path:filename,text:shownText,range:range,diff:showingDiff),
                     pinned:false,source:QuoteSource(path:filename,diff:showingDiff,content:shownText,selectedLines:showingDiff ? (pair?.lines ?? []) : CodeQuote.selectedLines(text:shownText,range:range)))
    }
    private func cite(_ item:ContextTray.Item) {
        recentReferences.remember(item,in:referenceScope)
        tray.add(item.text,pinned:item.pinned,source:item.source,preview:item.preview)
    }
    private func selectNumbered(_ lines:NumberedSelection,question:String?,editing:Bool = false) throws {
        if editing {
            guard ((wide || showingDiff) && lines.source == .worktree) || (!wide && !showingDiff && lines.source == .code) else {
                throw Failure("コードの行番号か、Diff で変更後の行番号を指定してください。")
            }
        }
        guard fileURL != nil,visualPage == 0 else {throw Failure("コードか差分を開いてください。")}
        if question != nil {
            guard history.current != nil,running == nil,!busy else {throw Failure("会話を開き、実行の終了後にもう一度お試しください。")}
        }
        let original = selection
        let priorSplit = splitSelection
        if wide {
            splitSelection = try lines.split(in:comparison)
            splitNavigationRevision &+= 1
        } else {
            selection = TextSelection(range:try lines.range(in:shownText,diff:showingDiff))
        }
        if let question {
            guard let item = wide ? splitReference : selectedReference else {
                selection = original
                splitSelection = priorSplit
                throw Failure("指定された行を引用できませんでした。")
            }
            if editing {
                var proposed = tray
                proposed.add(item.text,source:item.source)
                guard proposed.items.count == 1,let source = item.source,lines.matchesEdit(source),
                      RequestPreset.resolve(draft:question,sources:proposed.requestSources,canEdit:true) == .selectedEdit else {
                    selection = original
                    splitSelection = priorSplit
                    throw Failure("下書きと別の引用を整理し、抜粋にならない範囲で行を指定してください。")
                }
            }
            cite(item)
            draft = question
            focusOutput(false)
            if wide {wide = false}
        } else if !wide {focusOutput(true)}
        issue = ""
    }

    private func transcribed(_ target:VoiceTarget,_ result:DictationResult,_ context:SpokenReferences?) {
        guard target.scope == referenceScope else {return}
        recoveredTarget = nil
        recoveredSpeech = ""
        let text = result.text
        if let problem = result.issue {
            recoveredTarget = target
            recoveredSpeech = text
            issue = problem
            return
        }
        do {
            if let context,context.scope != referenceScope || context.tray != tray {
                throw Failure("録音開始時の作業場所または引用が変わりました。")
            }
            if context != nil,let lines = NumberedSelection.edit(text) {
                try selectNumbered(lines,question:target.appending(text,to:voiceTarget),editing:true)
                return
            }
            if context != nil,let lines = NumberedSelection.explanation(text) {
                try selectNumbered(lines,question:target.appending(text,to:voiceTarget))
                return
            }
            if let context,RequestPreset.requiresSelection(text),context.selection == nil {
                throw Failure("録音開始時に対象がありません。範囲を選択してから話してください。")
            }
            draft = try target.appending(text,to:voiceTarget)
            issue = ""
            if issue.isEmpty,let context,let mode = try context.fileRequest(text,current:pickingFiles && filesVisible && visualPage == 0 ? fileReferences:nil) {
                reviewingFiles = mode
                return
            }
            if issue.isEmpty,let options = context?.candidates(text) {
                if options.isEmpty {issue = "参照先がありません。対象を選んで引用してください。"}
                else if options.count == 1 {perform(.citeReference(options[0]))}
                else {referenceChoice = ReferenceChoice(scope:referenceScope,items:options)}
            }
        } catch {
            recoveredSpeech = text
            issue = error.localizedDescription
        }
    }

    private func prepareQuestion(direct:Bool = false) {
        guard !recordingLocked else {return}
        guard let agent = Harness(rawValue:recipient) else {perform(.save);return}
        guard library.remote != nil || workspace.hasPrefix("/") else {issue="作業範囲が不明です。";return}
        guard let snapshot,let branch = history.current else {issue="Takt Server に接続してください。";return}
        let text = composer.message
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return}
        var next = Question(agent:agent,root:root,branch:branch,session:snapshot.session,remote:library.remote,text:text,context:history.recentContext)
        do {try history.alternative?.validate(host:snapshot.host,workspace:workspace)}
        catch {issue=error.localizedDescription;return}
        next.isolated = history.alternative != nil
        next.host = snapshot.host
        next.origin = referenceScope
        next.composition = composer
        next.sources = tray.requestSources
        next.previousAnswer = history.previousAnswer
        let latest = RequestPreset.requestsLatestMerge(draft)
        if latest {
            next.previousMerge = history.latestMerge
            next.mergeLabel = "この枝の最新の合流"
        } else {
            next.previousMerge = history.previousMerge
        }
        next.forkContext = history.forkContext
        next.preset = RequestPreset.resolve(draft:draft,sources:next.sources,canEdit:next.canEdit && tray.items.count == 1)
        next.preparePreview(tray:tray,draft:draft,messages:history.messages)
        if [.mergePlan,.mergeVisual].contains(next.preset),next.previousMerge == nil {
            issue = latest ? "この枝に合流内容が見つかりません。対象の発言を引用してください。" :
                "末尾に合流内容がありません。「最新の合流を実装して」「最新の合流を図にして」でこの枝の最新の合流を指定できます。"
            return
        }
        if next.preset == .forkVisual && next.forkContext == nil {
            issue = "分岐元を添付できません。分岐した会話で対象の発言を引用してください。"
            return
        }
        if next.preset == .previousVisual && next.previousAnswer == nil {
            issue = "この会話の末尾に引用できる回答本文がありません。対象を引用して「図にして」と依頼してください。"
            return
        }
        do {
            next.previous = try HarnessLink.latest(notebook.url,branch:branch,host:snapshot.host,cwd:root.path,session:snapshot.session,agent:agent)
            if agent == .pi {
                next.model = try PiChoice.latest(notebook.url,branch:branch,host:snapshot.host,cwd:root.path,session:snapshot.session)
            }
        }
        catch {issue=error.localizedDescription;return}
        if direct,next.preset == .standard,tray.items.isEmpty,quote.isEmpty {
            perform(.send(next,.none,false,false))
        } else {pending = next}
    }

    @ViewState private var recoveryTask:Task<Void,Never>?
    private func reattach(_ run:RunRecord) {
        guard !busy,!recordingLocked,!wake.paused,library.remote==nil,
              let target=library.current,let snapshot,snapshot.host==TaktLocal.identity,
              snapshot.session==run.rexSession,run.outcome=="pending",
              let branch=history.current,run.recoveryHead==branch.head,
              history.runs[branch.head]?.id==run.id,let agent=Harness(rawValue:run.agent) else {
            issue="元の会話と実行先を確認してください。";return
        }
        let location=root,ledger=RunLedger(url:notebook.url,id:run.id)
        let scope=referenceScope
        busy=true;partial=run.draft;activeLedger=ledger
        terminalRunID=run.id;terminalPin=nil;executionLog=ExecutionLog()
        running=Task { @MainActor in
            defer {
                executionLog.disconnect();busy=false;running=nil;partial="";activeLedger=nil
                if run.editing {pendingEditRefresh=scope;refreshAfterEditing()}
            }
            do {
                try history.alternative?.validate(host:snapshot.host,workspace:workspace)
                let reply=try await rex.exchange(agent,root:location,session:snapshot.session,prompt:nil,
                    resuming:run,ledger:ledger,review:{[reviews] change in try await reviews.review(change)}) {text,events in
                        await MainActor.run {partial=text;executionLog=events}
                    }
                try Task.checkCancellation()
                guard library.current==target,root==location,branch==history.current,
                      self.snapshot?.sameTerminal(as:snapshot)==true,!reply.text.isEmpty else {
                    throw Failure("元の実行先を確認できません。")
                }
                history=try readHistory(.finish(branch,run.id,reply.text,.completed,commands:executionLog.receipts))
            } catch {
                issue=Task.isCancelled ? "中断を要求しました。実行結果は未確認です。":error.localizedDescription
                if Task.isCancelled {
                    do {history=try readHistory(.finish(branch,run.id,issue,.cancelled,commands:executionLog.receipts))}
                    catch {issue=error.localizedDescription}
                }
            }
        }
    }

    private func recoverAnswer(_ run:RunRecord) {
        guard !wake.paused,!busy,!recordingLocked,let agent = Harness(rawValue:run.agent),let link = run.recovery,let branch = history.current,
              let item = library.current,let snapshot,snapshot.host == link.host,
              snapshot.session == run.rexSession,root.path == link.cwd else {
            issue = "元の Takt Server 接続先、セッション、作業フォルダを確認してください。"
            return
        }
        let folder = library.remote
        busy = true
        recoveryTask = Task { @MainActor in
            defer {busy = false;recoveryTask = nil}
            do {
                try history.alternative?.validate(host:snapshot.host,workspace:workspace)
                let reply = try await rex.recoverSaved(agent,root:root,expected:snapshot,folder:folder,link:link)
                try Task.checkCancellation()
                guard !wake.paused,self.snapshot?.sameTerminal(as:snapshot) == true,
                      item == library.current,folder == library.remote,branch == history.current,
                      root.path.utf8.elementsEqual(link.cwd.utf8) else {throw Failure("作業場所が変わりました。")}
                history = try readHistory(.recover(branch,run.id,run.rexSession,link,reply.text,agent,reply.turn))
            } catch {issue = error.localizedDescription}
        }
    }

    @StateObject private var reviews = ReviewQueue()
    private func submit(_ question:Question,include:ContextChoice,visual:Bool,editing:Bool) {
        guard !editing || (question.canEdit && (!question.agent.usesQuotedEdit(question.sources) || !EditScope(question.sources).targets.isEmpty) && (question.branch.parent.isEmpty || (question.remote == nil && history.alternative != nil))) else {return}
        guard history.recipient == question.agent,snapshot?.host == question.host,library.remote == question.remote,
              (question.remote.map{$0.server == snapshot?.host && $0.key == workspace} ?? workspace.hasPrefix("/")), question.root == root, question.branch == history.current, snapshot?.session == question.session else {
            issue = "宛先が変わりました。再確認してください。";return
        }
        guard let outgoing = question.prompt(include,visual:visual,editing:editing),outgoing.utf8.count <= 120_000 else {
            issue = "添付内容と送信文の長さを確認してください。";return
        }
        let ledger = RunLedger(url:notebook.url,id:question.id.uuidString)
        do {
            try history.alternative?.validate(host:question.host,workspace:workspace)
            if question.persist {
                guard try HarnessLink.latest(notebook.url,branch:question.branch,host:question.host,cwd:question.root.path,session:question.session,agent:question.agent) == question.previous
                else {issue="会話が変わりました。再確認してください。";return}
            }
            history = try readHistory(.begin(question.branch,ledger.id,question.text,question.agent,question.session,editing,choice:question.model.map{PiChoice(host:question.host,cwd:question.root.path,model:$0)},verifyRecipient:true,editLocation:(question.host,question.root.path)))
        } catch { issue=error.localizedDescription; return }
        guard let sent = history.current else {return}
        drafts[sent.id] = nil
        draft = ""; partial = ""; executionLog = ExecutionLog(); terminalPin = nil; busy = true
        terminalRunID = ledger.id; terminalReference = nil
        activeLedger = ledger
        let editScope = referenceScope
        running = Task { @MainActor in
            defer {
                if let item = ledger.instruction {
                    if item.state == .waiting || item.state == .rejected {
                        if draft.isEmpty && !recordingLocked {draft = item.body}
                        issue += " 追加指示は未送信または受付拒否です。実行詳細で確認できます。"
                    } else if item.state == .dispatching || item.state == .unknown {
                        issue += " 追加指示の受付は未確認です。自動再送はしません。"
                    }
                }
                activeLedger = nil
                executionLog.disconnect(); busy=false; running=nil; partial=""
                if editing {pendingEditRefresh = editScope;refreshAfterEditing()}
            }
            do {
                let reply = try await rex.ask(question.agent,root:question.root,session:question.session,
                    prompt:outgoing,remote:question.remote,editing:editing,ledger:ledger,
                    saveHost:question.persist ? question.host:nil,previous:question.persist ? question.previous:nil,
                    selection:question.model.map(PiSelection.selected) ?? .standard,
                    editSources:question.sources,review:{ [reviews] change in try await reviews.review(change) }) { text,events in
                        await MainActor.run { partial = text; executionLog = events }
                    }
                history = try readHistory(.finish(sent,ledger.id,reply,.completed,commands:executionLog.receipts))
                tray.consume()
            } catch {
                let reason = Task.isCancelled ? (connectionIssue ?? "中断を要求しました。実行結果は不明です。") : error.localizedDescription
                issue = reason
                do {
                    if !partial.isEmpty {try ledger.checkpoint(partial)}
                    history = try readHistory(.finish(sent,ledger.id,reason,Task.isCancelled ? .cancelled:.unknown,commands:executionLog.receipts))
                }
                catch {issue += " 履歴を保存できませんでした。"}
            }
        }
    }

    @ViewState private var library = Library()
    @ViewState private var libraryPrompt:LibraryPrompt?
    private func readHistory(_ action:History.Action = .open) throws -> History {
        guard let item = library.current else {throw Failure("セッションを選択してください。")}
        return try notebook.history(workspace,action,session:item)
    }
    private func rememberReader() {
        guard !demo,let session=library.current,readerSession==session.id,let snapshot else {return}
        var range:NSRange?
        if case .selection(let selected) = selection?.indices,!selected.isEmpty {
            range = NSRange(selected,in:shownText)
        }
        let prefix = root.path == "/" ? "/" : root.path+"/"
        let dirs = expanded.sorted().filter{$0.hasPrefix(prefix)}.prefix(256).map{String($0.dropFirst(prefix.count))}
        var state = ReaderState(host:snapshot.host,path:filename,diff:showingDiff,visible:filesVisible,changesOnly:changesOnly,
                                expanded:dirs,selection:range,digest:filename.isEmpty ? nil:QuoteSource(path:filename,diff:showingDiff,content:shownText).digest,
                                x:readerOffset.x,y:readerOffset.y)
        guard let branch = history.current else {return}
        state.worktree = history.alternative?.id
        state.split = wide && showingDiff && !comparison.isEmpty
        if state.split == true {state.splitSelection = splitSelection}
        if let entry = visuals[visualPage] {
            state.visual = .init(message:entry.0,artifact:entry.1.id)
        }
        state.otherVisuals = [2,3].compactMap { page -> ReaderState.Visual? in
            guard page != visualPage,let entry = visuals[page] else {return nil}
            return .init(message:entry.0,artifact:entry.1.id)
        }
        do {try notebook.saveReader(state,session:session,branch:branch.id)} catch {issue=error.localizedDescription}
    }

    private func updateLibrary(_ action:Library.Action) throws {
        rememberReader()
        let updated:Library
        do {updated = try notebook.library(action,collectExpired:collectExpired)}
        catch {
            guard case .load = action,collectExpired else {throw error}
            updated = try notebook.library(action)
            collectExpired = false
            issue = "ゴミ箱の整理を取り消し、自動削除をオフにしました。"+error.localizedDescription
        }
        let changedRoute = library.remote != updated.remote
        if changedRoute || library.current != updated.current || workspace != (updated.current?.path ?? "") {
            if let current = history.current {drafts[current.id] = (draft,tray)}
            pendingJump = nil
            if changedRoute {snapshot = nil}
            visualPage = 0; visuals = [:]; executionLog = ExecutionLog()
            workspace = updated.current?.path ?? ""
            draft = ""; tray = ContextTray(); history = History(); listing = [:]; expanded = []
            readerSession = ""; readerOffset = .zero; showingDiff = false; changesOnly = true
            changedFiles = []; statusError = ""
            fileURL = nil; comparison = []; wide = false; changes = ""; filesVisible = true
            selection = nil; bodyText = ""; filename = ""
        }
        library = updated
    }
    @ViewState private var visualPage = 0
    @ViewState private var visuals:[Int:(String,Artifact)] = [:]
    @ViewState private var visualHistory = VisualHistory(messages:[],page:0)
    private func updateVisualHistory() {
        visualHistory = VisualHistory(messages:visualPage == 0 ? [] : history.messages,page:visualPage)
    }
    private func openVisual(_ item:Artifact, message:String) {
        focusOutput(true)
        visuals[item.page] = (message,item)
        visualPage = item.page
        wide = false
        if !busy {rememberReader()}
    }
    private var composer:ComposerDraft {ComposerDraft(text:draft,tray:tray)}
    private func restoreComposer(_ state:History) {
        let stored = state.saved
        (draft,tray) = drafts[state.current?.id ?? ""] ?? (stored?.text ?? "",stored?.tray ?? ContextTray())
    }
    private func resetReader() {
        readerSession = ""; readerOffset = .zero; showingDiff = false; changesOnly = true
        changedFiles = []; statusError = ""; filesVisible = true; expanded = []; listing = [:]
        selection = nil; fileURL = nil; filename = ""; bodyText = ""; changes = ""; comparison = []; wide = false
        visualPage = 0; visuals = [:]; snapshot = nil
    }

    private func beforeSleep() {
        guard !demo else {return}
        wake = .sleeping
        wakeFailure = ""
        if let recoveryTask {
            recoveryTask.cancel()
            wakeFailure = "保存済み回答の照合を中断しました。質問は再送していません。復帰後にもう一度照合できます。"
        }
        rememberReader()
        guard let ledger = activeLedger else {return}
        do {
            if !partial.isEmpty {try ledger.checkpoint(partial)}
        } catch {wakeFailure = "途中の回答を保存できませんでした。"}
    }

    private func checkAfterWake(_ token:UUID) async {
        // A refresh may have removed the old snapshot while reading a new one.
        while busy && running == nil {
            do {try await Task.sleep(for:.milliseconds(150))} catch {return}
        }
        guard !Task.isCancelled,wake == .checking(token) else {return}
        guard let expected = snapshot,!demo else {
            if wake.finish(token),!wakeFailure.isEmpty {issue = wakeFailure}
            return
        }
        #if RENDER_TEST
        defer {startupResult?(history.current?.id ?? "",visualPage,snapshot != nil,issue)}
        #endif
        let folder = library.remote
        do {
            let observed = try await rex.verifyAfterWake(expected,folder:folder)
            guard !Task.isCancelled,wake.finish(token) else {return}
            guard snapshot?.sameTerminal(as:expected) == true,folder == library.remote else {return}
            snapshot = observed
            if !wakeFailure.isEmpty {issue = wakeFailure}
            refreshAfterEditing()
        } catch {
            guard !Task.isCancelled,wake.finish(token),snapshot?.sameTerminal(as:expected) == true,folder == library.remote else {return}
            let warning = [wakeFailure,"復帰後に Takt Server の接続を確認できません。質問は再送していません。",error.localizedDescription]
                .filter{!$0.isEmpty}.joined(separator:" ")
            pending = nil
            commitTarget = nil
            pendingEditRefresh = nil
            if let review = reviews.current {reviews.decide(review.id,false)}
            running?.cancel()
            snapshot = nil
            connectionIssue = warning
            issue = warning
        }
    }

    private func refreshAfterEditing() {
        guard !wake.paused,let scope = pendingEditRefresh,!busy,!recordingLocked else {return}
        pendingEditRefresh = nil
        guard !demo,scope == referenceScope else {return}
        perform(.afterEdit(scope))
    }

    enum Command { case closeInterrupted(ThreadNode,String), afterEdit(ReferenceScope), citeReference(ContextTray.Item), alternative(Alternative), context(ContextTray.Action), storeDraft(Bool), recallDraft, citeDiff(String,pinned:Bool = false), citeTerminal(String), source(Artifact.Destination,ReferenceScope), library(Library.Action), send(Question,ContextChoice,Bool,Bool), toggleFiles, switchPage(Bool,expand:Bool = false), refresh, choose, visit(URL), read(URL), attach, save, navigate(History.Action) }
    #if APP_RESTART_TEST
    private func verifyFixtureEdits() async throws {
        RestartFixture.editsStarted = true
        try await RestartFixture.verifyRecordingKeys()
        try await ConfirmQuestion.verifyHistoryKeys()
        DispatchQueue.main.asyncAfter(deadline:.now()+120) {RestartFixture.fail("edit workflow timeout")}
        guard let snap = snapshot,library.remote == nil,root.path == RestartFixture.root.path,
              history.current?.parent == "",history.recipient == .codex else {RestartFixture.fail("edit scope")}
        let file = root.appendingPathComponent("Number.swift")
        func operate(_ text:String,cancel:Bool = false,position:Int? = nil) async throws {
            if wide {
                // Split Diff occupies the entire window. Exercise its registry directly.
                let request = OperationRequest.parse(text,spoken:false)
                execute(request.intent,request.name)
            } else {
                guard OperationRequest.parse(text,spoken:false).intent != .unknown else {RestartFixture.fail("unknown operation")}
                RestartFixture.operationPosition=position
                defer {RestartFixture.operationPosition=nil}
                if !operating {toggleDestination()}
                composerText.wrappedValue=text
                try await Task.sleep(for:.milliseconds(80))
                submitOperation()
                try await Task.sleep(for:.milliseconds(180))
                guard reviewingOperation,NSApp.keyWindow?.attachedSheet == nil else {RestartFixture.fail("inline review")}
                if position != nil {RestartFixture.capture("candidate")}
                if cancel {toggleDestination();return}
                submitOperation()
                try await Task.sleep(for:.milliseconds(220))
                guard !reviewingOperation,operationDraft.isEmpty else {RestartFixture.fail("inline confirmation")}
                destination = .session
            }
            for _ in 0..<200 {
                if !busy && !reviewingOperation {return}
                try await Task.sleep(for:.milliseconds(50))
            }
            RestartFixture.fail("tree command did not finish")
        }
        let previousLog = executionLog
        executionLog.codex("item/completed",["item":["type":"commandExecution","id":"test","command":"swift test","status":"completed","exitCode":1]])
        executionLog.codex("item/completed",["item":["type":"commandExecution","id":"build","command":"swift build","status":"completed","exitCode":0]])
        try await operate("失敗したコマンドを表示して")
        guard terminalPin == "test",terminalExpanded else {RestartFixture.fail("failed job")}
        try await operate("次のコマンドを表示して")
        guard terminalPin == "build" else {RestartFixture.fail("next job")}
        try await operate("最新の実行を追って")
        guard terminalPin == nil,history.runs.isEmpty else {RestartFixture.fail("follow job")}
        executionLog = previousLog
        print("PASS terminal commands / failure / next / follow / no execution")
        try await operate("Sources フォルダを開いて")
        let nested = "Sources/Number.swift"
        guard operationTree.contains(where:{$0.path == nested && $0.file}),filesVisible else {
            RestartFixture.fail("expand Sources")
        }
        try await operate("Sources フォルダを開いて")
        try await operate(nested+"を開いて")
        guard filename == nested,bodyText == "let number = 123\n",!showingDiff else {RestartFixture.fail("nested reader")}
        try await Task.sleep(for:.milliseconds(350))
        RestartFixture.capture("named-file")
        try await operate("Number.swiftを開いて",cancel:true)
        guard filename == nested,bodyText == "let number = 123\n" else {RestartFixture.fail("ambiguous cancel")}
        let candidates = operationTree.filter{$0.file && $0.path.hasSuffix("Number.swift")}
        guard candidates.count == 2,let index = candidates.firstIndex(where:{$0.path == "Number.swift"}) else {
            RestartFixture.fail("root file absent")
        }
        try await operate("Number.swiftを開いて",position:index+1)
        guard fileURL?.path == file.path,filename == "Number.swift",bodyText == "let number = 7\n" else {
            RestartFixture.fail("root reader")
        }
        print("PASS live Takt Server / inline command / named folder / nested file / ambiguous cancel / root selection")
        guard let current = history.current else {RestartFixture.fail("missing branch")}
        let old = RestartFixture.draft.tray.items[0]
        var stale = Question(agent:.codex,root:root,branch:current,session:snap.session,remote:nil,
                             text:old.text+"\n\nここだけ修正",context:"")
        stale.origin = referenceScope
        stale.host = snap.host
        stale.sources = [old.source!]
        stale.preset = .selectedEdit
        try await load(root.appendingPathComponent(nested),diff:false)
        pending = stale
        await RestartFixture.confirmationSheet(cancel:false,inspect:false,staleEdit:true)
        for _ in 0..<100 {
            if !busy && pendingSource == nil && filename == "Number.swift" {break}
            try await Task.sleep(for:.milliseconds(50))
        }
        guard filename == "Number.swift",bodyText == "let number = 7\n",selection == nil,
              pending == nil,running == nil,history.current == current,history.runs.isEmpty,
              try String(contentsOf:file,encoding:.utf8) == "let number = 7\n" else {RestartFixture.fail("stale edit sent")}
        let beforeTray = tray
        tray = RestartFixture.draft.tray
        let beforeDraft = draft
        try await operate("１行目を選択して")
        guard selectedReference?.source?.selectedLines == [1],tray == RestartFixture.draft.tray else {RestartFixture.fail("numbered code selection")}
        execute(OperationRequest.parse("引用を差し替えて",spoken:true).intent,"")
        guard tray.items.count == 2,tray.items[0].pinned,tray.items[0].source?.matches(bodyText) == true,
              tray.items[0].source?.selectedLines == [1],tray.items[1] == RestartFixture.draft.tray.items[1],
              draft == beforeDraft else {RestartFixture.fail("replaced pinned code")}
        try await Task.sleep(for:.milliseconds(200))
        tray = beforeTray
        selection = nil
        let captured = voiceTarget
        let refs = recentReferences.capture(in:referenceScope,selection:nil,tray:tray)
        var priorTarget = captured
        priorTarget.scope.block += "-priorTarget"
        transcribed(captured,DictationResult(text:"復元候補",finalized:false,status:"中断"),refs)
        transcribed(priorTarget,DictationResult(text:"１行目だけ直して",finalized:true,status:""),refs)
        guard recoveredSpeech == "復元候補",recoveredTarget == captured,issue == "中断",
              draft == beforeDraft,tray == beforeTray,selection == nil else {RestartFixture.fail("late dictation replaced recovery")}
        print("PASS late dictation / changed terminal / preserved partial and draft")
        transcribed(captured,DictationResult(text:"２行目を説明して",finalized:true,status:""),refs)
        guard !issue.isEmpty,draft == beforeDraft,tray == beforeTray,selection == nil else {RestartFixture.fail("invalid numbered explanation")}
        transcribed(captured,DictationResult(text:"１行目を説明して",finalized:true,status:""),refs)
        guard draft.hasSuffix("１行目を説明して"),tray.items.last?.source?.selectedLines == [1],
              history.runs.isEmpty,pending == nil else {RestartFixture.fail("numbered explanation")}
        draft = beforeDraft
        tray = beforeTray
        selection = nil
        transcribed(voiceTarget,DictationResult(text:"１行目を図で説明して",finalized:true,status:""),refs)
        for harness in [Harness.codex,.pi] {
            var question = Question(agent:harness,root:root,branch:current,session:snap.session,remote:nil,text:composer.message,context:"")
            question.composition = composer
            question.sources = tray.requestSources
            question.preset = RequestPreset.resolve(draft:draft,sources:question.sources,canEdit:true)
            guard question.preset == .visual,let prompt = question.prompt(.none,visual:true,editing:false),
                  prompt.contains("format diagram"),prompt.contains("let number = 7"),prompt.contains("highlight"),
                  prompt.contains("１行目を図で説明して"),prompt.contains("HEAD や Diff"),
                  question.prompt(.none,visual:false,editing:false) == "質問\n"+composer.message,
                  pending == nil,history.runs.isEmpty else {RestartFixture.fail("line diagram prompt")}
        }
        draft = beforeDraft
        tray = beforeTray
        selection = nil
        tray = ContextTray()
        draft = ""
        let cleanRefs = recentReferences.capture(in:referenceScope,selection:nil,tray:tray)
        transcribed(voiceTarget,DictationResult(text:"１行目だけ直して",finalized:true,status:""),cleanRefs)
        guard draft == "１行目だけ直して",tray.items.count == 1,tray.items.first?.source?.selectedLines == [1],
              RequestPreset.resolve(draft:draft,sources:tray.requestSources,canEdit:true) == .selectedEdit,
              pending == nil,history.runs.isEmpty else {RestartFixture.fail("numbered code edit")}
        draft = beforeDraft
        tray = beforeTray
        selection = nil
        print("PASS numbered code edit / dictation draft / no send")
        print("PASS numbered diagram / Codex and Pi prompts / skill toggle / no send")
        print("PASS numbered speech draft / invalid range preserved / no send")
        print("PASS replace code citation / pin / adjacent quote and draft preserved")
        print("PASS stale edit / source reopened without selection / blocked before Codex / unchanged ledger and file")
        for mode in ["reject","stale","accept"] {
            guard let branch = history.current,bodyText == "let number = 7\n" else {RestartFixture.fail("initial editor")}
            var question = Question(agent:.codex,root:root,branch:branch,session:snap.session,remote:nil,
                                    text:"数字を8に変更して",context:"")
            question.host = snap.host
            perform(.send(question,.none,false,true))
            guard let job = running,let ledger = activeLedger else {RestartFixture.fail("edit job")}
            while running != nil && reviews.current == nil {try await Task.sleep(for:.milliseconds(50))}
            try await Task.sleep(for:.milliseconds(450))
            guard let review = reviews.current,review.files.map(\.id) == ["Number.swift"],
                  review.files.first?.original == Data("let number = 7\n".utf8),
                  try String(contentsOf:file,encoding:.utf8) == "let number = 7\n" else {RestartFixture.fail("preapproval")}
            try await RestartFixture.reviewSheet(mode,file:file)
            await job.value
            while busy {try await Task.sleep(for:.milliseconds(50))}
            let expected = mode == "accept" ? 8 : mode == "stale" ? 9 : 7
            let text = "let number = "+String(expected)+"\n"
            let stored = try readHistory()
            guard try String(contentsOf:file,encoding:.utf8) == text,bodyText == text,
                  let run = stored.runs.values.first(where:{$0.id == ledger.id}),run.outcome == "completed",
                  run.recheckFailed == (mode == "stale"),
                  run.decisions.count == 1,run.decisions[0].contains(mode == "accept" ? "今回のみ許可":"拒否"),
                  stored.messages.last?.body == (mode == "accept" ? "accepted":"declined")
            else {RestartFixture.fail("postapproval "+mode)}
            if mode == "stale" {
                guard run.conflictFiles(host:snap.host,root:root.path,session:snap.session) == ["Number.swift"],
                      run.conflictFiles(host:"",root:root.path,session:snap.session).isEmpty,
                      run.conflictFiles(host:snap.host,root:root.path+"-other",session:snap.session).isEmpty,
                      run.conflictFiles(host:snap.host,root:root.path,session:snap.session+"-other").isEmpty
                else {RestartFixture.fail("conflict scope")}
                let other = root.appendingPathComponent("Other.swift")
                try "let other = 10\n".write(to:other,atomically:true,encoding:.utf8)
                try await load(other,diff:false)
                guard filename == "Other.swift" else {RestartFixture.fail("other file")}
                try await Task.sleep(for:.milliseconds(300))
                guard let menu = NSApp.mainMenu,
                      let item = menu.items.compactMap({$0.submenu?.item(withTitle:TaktIntent.conflictDiff.title)}).first,
                      item.keyEquivalent == "d",item.keyEquivalentModifierMask == [.control,.option,.command]
                else {RestartFixture.fail("conflict shortcut registration")}
                let request = OperationRequest.parse("競合の差分を開いて",spoken:true)
                execute(request.intent,"")
                try await Task.sleep(for:.milliseconds(100))
                while busy {try await Task.sleep(for:.milliseconds(50))}
                guard filename == "Number.swift",showingDiff,statusError.isEmpty,changes.contains("-let number = 7"),
                      changes.contains("+let number = 9"),!changes.contains("+let number = 8") else {
                    RestartFixture.fail("conflict diff")
                }
                try await Task.sleep(for:.milliseconds(450))
                RestartFixture.capture("conflict")
                let oldDiff = QuoteSource(path:filename,diff:true,content:changes,selectedLines:[1])
                let previousCount = history.runs.count
                guard let latest = history.current else {RestartFixture.fail("diff branch")}
                var diffRequest = Question(agent:.codex,root:root,branch:latest,session:snap.session,
                                           remote:nil,text:changes+"\n\nここだけ修正",context:"")
                diffRequest.host = snap.host
                diffRequest.origin = referenceScope
                diffRequest.sources = [oldDiff]
                diffRequest.preset = .selectedEdit
                try "let number = 11\n".write(to:file,atomically:true,encoding:.utf8)
                try await load(other,diff:false)
                pending = diffRequest
                await RestartFixture.confirmationSheet(cancel:false,inspect:false,staleEdit:true)
                for _ in 0..<120 {
                    if !busy && pendingSource == nil && showingDiff {break}
                    try await Task.sleep(for:.milliseconds(50))
                }
                guard filename == "Number.swift",showingDiff,selection == nil,
                      changes.contains("+let number = 11"),!changes.contains("+let number = 9"),
                      history.runs.count == previousCount,history.current == latest else {RestartFixture.fail("reopen latest diff")}
                let originalTray = tray
                tray.add("old patch",source:oldDiff)
                guard let updated = changes.range(of:"+let number = 11") else {RestartFixture.fail("diff reselect")}
                selection = TextSelection(range:updated)
                try await Task.sleep(for:.milliseconds(350))
                RestartFixture.capture("replace-diff")
                execute(.replaceCitation,"")
                guard tray.items.last?.source?.matches(changes) == true,
                      tray.items.last?.source?.selectedLines == [1],tray.items.last?.pinned == false,
                      tray.items.last?.text.contains("let number = 11") == true else {RestartFixture.fail("updated Diff citation")}
                tray = originalTray
                selection = nil
                tray.add("previous split patch",pinned:true,source:oldDiff)
                guard let row = comparison.firstIndex(where:{$0.left?.number == 1 && $0.right?.number == 1}) else {RestartFixture.fail("split row")}
                wide = true
                try await operate("変更前の1行目を選択して")
                try await Task.sleep(for:.milliseconds(350))
                RestartFixture.capture("replace-split")
                try await operate("引用を差し替えて")
                guard !wide,let updatedItem = tray.items.last,updatedItem.pinned,
                      updatedItem.source?.matches(changes) == true,updatedItem.source?.selectedLines == [1],
                      updatedItem.text.contains("let number = 7"),updatedItem.text.contains("let number = 11")
                else {RestartFixture.fail("split replacement")}
                tray = originalTray
                for pinned in [false,true] {
                    wide = true
                    splitSelection = nil
                    try await operate("差分の次の行へ")
                    if !pinned {try await operate("変更前を選択して")}
                    guard splitSelection == PatchSelection(right:pinned,anchor:row,end:row) else {RestartFixture.fail("split navigation")}
                    try await Task.sleep(for:.milliseconds(350))
                    if pinned {RestartFixture.capture("pin-split")}
                    try await operate(pinned ? "ここを固定して":"ここを引用して")
                    guard !wide,let quote = tray.items.last,quote.pinned == pinned,
                          quote.source?.selectedLines == [1],quote.source?.matches(changes) == true,
                          quote.text.contains("let number = 7"),quote.text.contains("let number = 11")
                    else {RestartFixture.fail("split command citation")}
                    tray = originalTray
                }
                let priorDraft = draft
                wide = true
                try await operate("変更後の1行目を解説して")
                guard !wide,let pair = tray.items.last,pair.text.contains("let number = 7"),
                      pair.text.contains("let number = 11"),draft.hasSuffix("変更後の1行目を解説して"),
                      history.runs.count == previousCount,pending == nil else {RestartFixture.fail("split explanation draft")}
                draft = priorDraft
                tray = originalTray
                wide = true
                try await operate("変更前の1行目を図解して")
                guard !wide,let diagramQuote = tray.items.last,diagramQuote.text.contains("let number = 7"),
                      diagramQuote.text.contains("let number = 11"),RequestPreset.requestsLineDiagram(draft),
                      history.runs.count == previousCount,pending == nil else {RestartFixture.fail("split diagram draft")}
                draft = priorDraft
                tray = originalTray
                draft = ""
                tray = ContextTray()
                wide = true
                try await operate("変更前の1行目だけ修正して")
                guard wide,!issue.isEmpty,draft.isEmpty,tray.items.isEmpty else {RestartFixture.fail("HEAD edit")}
                try await operate("変更後の1行目だけ修正して")
                guard !wide,draft == "変更後の1行目だけ修正して",tray.items.count == 1,
                      let editPair = tray.items.first,editPair.text.contains("let number = 7"),editPair.text.contains("let number = 11"),
                      RequestPreset.resolve(draft:draft,sources:tray.requestSources,canEdit:true) == .selectedEdit,
                      history.runs.count == previousCount,pending == nil else {RestartFixture.fail("numbered diff edit")}
                draft = priorDraft
                tray = originalTray
                tray = ContextTray()
                draft = ""
                selection = nil
                try await operate("変更後の、一行目だけ、修正して。")
                guard !wide,showingDiff,draft == "変更後の、一行目だけ、修正して。",tray.items.count == 1,
                      let unified = tray.items.first,unified.text.contains("let number = 7"),
                      unified.text.contains("let number = 11"),unified.source?.selectedLines == [1],
                      selectedReference == unified,history.runs.count == previousCount,pending == nil
                else {RestartFixture.fail("unified numbered edit")}
                draft = priorDraft
                tray = originalTray
                selection = nil
                print("PASS unified numbered edit / paired worktree / no send")
                print("PASS numbered edit / reject HEAD / paired worktree / no send")
                print("PASS split diagram / HEAD / paired worktree / no send")
                print("PASS split explanation / both sides / no send")
                print("PASS split command / temporary HEAD / pinned worktree / paired lines")
                print("PASS replace split HEAD citation / paired lines / pinned")
                print("PASS replace Diff citation / selected worktree line / temporary")
                print("PASS stale Diff / reopen current patch / no automatic line selection or new run")
                print("PASS conflict / Git Diff / external change preserved")
                try "let number = 7\n".write(to:file,atomically:true,encoding:.utf8)
                try await load(file,diff:false)
            }
            print("PASS live Takt Server / Codex fixture / approval sheet / editor / ledger",mode)
            fflush(nil)
        }
        RestartFixture.capture("edit")
        guard root == RestartFixture.root,library.remote == nil else {RestartFixture.fail("stage scope")}
        for cancel in [true,false] {
            try await operate("ステージして")
            guard let stage = commitTarget,stage.staging == ["Number.swift"],stage.folder == nil,
                  stage.root == RestartFixture.root else {RestartFixture.fail("stage request")}
            try await RestartFixture.verifyStagePanel(rex,stage,cancel:cancel)
            for _ in 0..<200 {
                if commitTarget == nil && !busy {break}
                try await Task.sleep(for:.milliseconds(50))
            }
            guard commitTarget == nil,!busy else {RestartFixture.fail("stage refresh")}
        }
        try await operate("コミットして")
        guard let target = commitTarget else {RestartFixture.fail("commit request")}
        try await RestartFixture.verifyCommitPanel(rex,target)
        NSApp.terminate(nil)
    }
    #endif

    private func perform(_ command: Command,opening:SetupTarget? = nil) {
        guard !wake.paused,!recordingLocked else {return}
        if case .toggleFiles = command {
            withAnimation(reduceMotion ? nil : .easeInOut(duration:0.18)) { filesVisible.toggle() }
            return
        }
        guard !busy else { return }
        switch command {
        case .afterEdit: break
        default: issue = ""
        }
        switch command {
        case .send(let request,let include,let visual,let editing): submit(request,include:include,visual:visual,editing:editing)
        case .choose:
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            guard panel.runModal() == .OK, let url = panel.url else { return }
            perform(.library(.add(url.standardizedFileURL.path)))
        case .library(let change):
            do {try updateLibrary(change)} catch {issue=error.localizedDescription;return}
            focusOutput(false)
            perform(.refresh,opening:opening)
        case .context(let action): tray.apply(action)
        case .storeDraft(let remove):
            guard let current = history.current else {return}
            do {
                history = try readHistory(.saveDraft(current,history.saved,remove ? nil:composer))
            } catch {issue=error.localizedDescription}
        case .recallDraft:
            guard let saved = history.saved else {return}
            (draft,tray) = (saved.text,saved.tray)
        case .save:
            let text = [quote,draft].filter { !$0.isEmpty }.joined(separator:"\n\n")
            guard !workspace.isEmpty, !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
            do {
                guard let current = history.current else {return}
                history = try readHistory(.append(current,text,"memo"))
                drafts[current.id] = nil
                draft = ""; tray.consume()
            } catch { issue = error.localizedDescription }
        case .alternative(let plan):
            guard let snapshot,let branch = history.current,branch.id == plan.branch,!branch.parent.isEmpty,
                  history.alternative == nil,plan.workspace == workspace,library.remote == nil else {return}
            busy = true
            Task {
                do {
                    try await rex.createAlternative(plan,session:snapshot.session)
                    history = try readHistory(.isolate(branch,plan))
                    resetReader()
                    busy = false
                    perform(.refresh)
                } catch {
                    busy = false
                    issue = error.localizedDescription+" 作成先を確認してください。"+plan.destination.path
                }
            }
        case .closeInterrupted(let branch,let id):
            guard activeLedger == nil,running == nil else {return}
            do {history = try readHistory(.acknowledgeInterrupted(branch,id))}
            catch {issue = error.localizedDescription}
        case .navigate(let action):
            do {
                if case .recipient = action {
                    history = try readHistory(action)
                    return
                }
                if case .reveal = action {
                    history = try readHistory(action)
                    return
                }
                if case .fold = action {
                    history = try readHistory(action)
                    return
                }
                rememberReader()
                let prior = history.current?.id
                let shared = history.alternative == nil
                let updated = try readHistory(action)
                if let old = history.current {drafts[old.id] = (draft,tray)}
                visualPage = 0; visuals = [:]; executionLog = ExecutionLog()
                if prior != updated.current?.id {pendingJump = nil;focusOutput(false)}
                let order = history.orderedBranches().map{$0.0.id}
                goingBack = (order.firstIndex(of:updated.current?.id ?? "") ?? order.count) < (order.firstIndex(of:history.current?.id ?? "") ?? 0)
                withAnimation(reduceMotion ? nil : .easeInOut(duration:0.32)) {
                    history = updated
                    restoreComposer(updated)
                }
                if prior != updated.current?.id {
                    if case .fork = action,shared,updated.alternative == nil {
                        rememberReader()
                    }
                    resetReader()
                    perform(.refresh)
                }
            } catch { issue = error.localizedDescription }
        case .citeReference(let item): cite(item)
        case .citeDiff(let excerpt,let pinned):
            guard history.current != nil,var item = splitReference,item.text.utf8.elementsEqual(excerpt.utf8) else {
                issue = "選択が変わりました。差分を選び直してください。"
                return
            }
            item.pinned = pinned
            cite(item)
            wide = false
        case .citeTerminal(let excerpt): cite(.init(text:excerpt,pinned:false))
        case .attach:
            if let item = selectedReference {cite(item)}
        default:
            busy = true
            Task {
                defer {
                    busy = false
                    rememberReader()
                    #if APP_RESTART_TEST
                    if case .refresh = command {
                        Task { @MainActor in
                            try? await Task.sleep(for:.milliseconds(600))
                            if RestartFixture.phase == "edit" {
                                guard !RestartFixture.editsStarted else {return}
                                guard let session = library.current else {RestartFixture.fail("session selection")}
                                if session.title == "Piの確認" || session.title == "メモの確認" {
                                    let pi = session.title == "Piの確認"
                                    guard history.recipient == (pi ? .pi:nil),history.runs.isEmpty,history.messages.isEmpty else {
                                        RestartFixture.fail("wrong initial recipient")
                                    }
                                    print("PASS initial recipient after confirmation",session.title)
                                    execute(.newSession,session.space)
                                    await RestartFixture.createSession(cancel:false,choice:pi ? 1:2)
                                    return
                                }
                                if session.title != "編集の確認" {
                                    let count = library.sessions.count
                                    execute(.newSession,session.space)
                                    await RestartFixture.createSession(cancel:true)
                                    guard library.current == session,library.sessions.count == count,history.recipient == .pi else {
                                        RestartFixture.fail("cancel session changed parent")
                                    }
                                    execute(.newSession,session.space)
                                    await RestartFixture.createSession(cancel:false,choice:3)
                                    return
                                }
                                guard history.recipient == .codex,history.runs.isEmpty,history.messages.isEmpty,
                                      let previous = library.sessions.first(where:{$0.space == session.space && $0.title == "開発メモ"}),
                                      let before = try? notebook.history(root.path,session:previous),before.recipient == .pi,
                                      before.saved?.quote.hasSuffix("中断前の回答") == true else {RestartFixture.fail("session recipient or isolation")}
                                print("PASS session sheet / shortcuts / Esc / Return / Codex / prior Pi fork isolated")
                                do {try await verifyFixtureEdits()} catch {RestartFixture.fail("edit check")}
                                return
                            }
                            if RestartFixture.phase == "reopen" {
                                if history.branches.count == 3 {
                                    RestartFixture.verifyPartialFork(history,composer:composer)
                                    RestartFixture.capture("partial-fork")
                                    NSApp.terminate(nil)
                                    return
                                }
                                RestartFixture.verifyReopen(history,composer:composer,active:running != nil || activeLedger != nil)
                                let before = composer
                                execute(.quotePartial,"")
                                await RestartFixture.partialShortcut(53)
                                guard quoting == nil,composer == before,history.branches.count == 2 else {RestartFixture.fail("partial cancel")}
                                execute(.quotePartial,"")
                                await RestartFixture.partialShortcut(11)
                                return
                            }
                            await RestartFixture.verifyComposer(composer,recipient:recipient,rex:rex,snapshot:snapshot)
                            if RestartFixture.phase == "restore" {
                                let prior = NSApp.windows.filter(\.isVisible)
                                execute(.showReferences,"")
                                await RestartFixture.verifyReferences(prior:prior,read:{tray})
                                showQuotes = false
                                try? await Task.sleep(for:.milliseconds(350))
                            }
                            if RestartFixture.phase == "restore",let entry = visuals[3] {
                                let before = composer
                                await RestartFixture.verifyCommentSheet(title:entry.1.title)
                                guard composer == before,!recordingLocked else {RestartFixture.fail("comment changed chat")}
                            }
                            RestartFixture.verify(session:library.current,history:history,page:visualPage,visuals:visuals,
                                                  file:filename,selected:selected,issue:issue,connected:snapshot != nil)
                            if RestartFixture.phase == "changed" {
                                guard let snap = snapshot,library.remote == nil,root.path == RestartFixture.root.path else {
                                    RestartFixture.fail("isolated local target")
                                }
                                let selected = PiModel(["provider":"ollama-cloud","id":"deepseek-fixture"])!
                                for interrupt in [false,true] {
                                    guard let branch = history.current else {RestartFixture.fail("branch")}
                                    let text = interrupt ? "中断テスト" : composer.message
                                    var question = Question(agent:.pi,root:root,branch:branch,session:snap.session,
                                                            remote:nil,text:text,context:"")
                                    question.host = snap.host
                                    if !interrupt {
                                        question.composition = composer
                                        question.sources = composer.tray.requestSources
                                    }
                                    if interrupt {
                                        guard let saved = try? PiChoice.latest(notebook.url,branch:branch,host:snap.host,cwd:root.path,session:snap.session),
                                              saved == selected else {RestartFixture.fail("saved Pi provider and model")}
                                        question.model = saved
                                    }
                                    if !interrupt {
                                        pending = question
                                        await RestartFixture.confirmationSheet(cancel:true,inspect:false)
                                        guard pending == nil,running == nil,history.current == branch else {RestartFixture.fail("Pi cancel")}
                                    }
                                    pending = question
                                    await RestartFixture.confirmationSheet(cancel:false,inspect:!interrupt)
                                    guard let job = running,let ledger = activeLedger else {RestartFixture.fail("stream start")}
                                    let marker = interrupt ? "中断前の回答" : "再生位置を維持します。"
                                    while running != nil && !partial.hasSuffix(marker) {
                                        try? await Task.sleep(for:.milliseconds(50))
                                    }
                                    guard executionLog.accepted,partial.hasSuffix(marker) else {RestartFixture.fail("stream receive")}
                                    if interrupt {
                                        job.cancel()
                                    } else {
                                        draft = "変更前の挙動も確認して"
                                        try? await Task.sleep(for:.milliseconds(450))
                                        RestartFixture.capture("stream")
                                        guard executionLog.runningCount == 1,executionLog.problems.first?.id == "failed-test" else {RestartFixture.fail("stream jobs")}
                                        await RestartFixture.terminalKey("f",3)
                                        guard terminalPin == "failed-test",running != nil else {RestartFixture.fail("live failure pin")}
                                        RestartFixture.capture("stream-failure")
                                        await RestartFixture.terminalKey("]",30)
                                        guard terminalPin == "recheck" else {RestartFixture.fail("live next")}
                                        await RestartFixture.terminalKey("[",33)
                                        guard terminalPin == "failed-test" else {RestartFixture.fail("live prior")}
                                        print("PASS live terminal / failure / next / previous / stream still open")
                                        do {try ledger.enqueue(draft,agent:.pi)} catch {RestartFixture.fail("enqueue")}
                                        draft = ""
                                    }
                                    await job.value
                                    guard running == nil,!busy,let saved = try? readHistory(),
                                          let run = saved.runs.values.first(where:{$0.id == ledger.id}) else {
                                        RestartFixture.fail("stream cleanup")
                                    }
                                    RestartFixture.verifyRun(saved,run:run,interrupt:interrupt)
                                    if !interrupt {
                                        try? await Task.sleep(for:.milliseconds(240))
                                        RestartFixture.selectTerminalText()
                                        try? await Task.sleep(for:.milliseconds(240))
                                        guard terminalReference?.text.hasSuffix("queue failed") == true else {RestartFixture.fail("terminal reference")}
                                        await RestartFixture.terminalKey("l",37)
                                        guard terminalPin == nil,terminalReference == nil,executionLog.latest?.id == "recheck" else {RestartFixture.fail("stale terminal reference")}
                                        print("PASS terminal / selected excerpt cleared / follow after completion")
                                        guard let answer = saved.previousAnswer,let node = saved.current else {RestartFixture.fail("previous answer")}
                                        var diagram = Question(agent:.pi,root:root,branch:node,session:snap.session,remote:nil,text:"図にして",context:"")
                                        diagram.previousAnswer = answer
                                        diagram.preset = .visual
                                        diagram.composition = ComposerDraft(text:diagram.text,tray:ContextTray())
                                        guard diagram.offersPreviousDiagram,
                                              diagram.prompt(.none,visual:true,editing:false)?.contains(answer.text) == false,
                                              diagram.prompt(.previous,visual:true,editing:false)?.contains(answer.text) == true
                                        else {RestartFixture.fail("diagram history scope")}
                                        pending = diagram
                                        await RestartFixture.confirmationSheet(cancel:true,inspect:false,diagram:true)
                                        guard pending == nil,running == nil,history.current == node else {RestartFixture.fail("diagram cancellation")}
                                        print("PASS previous diagram / explicit attachment / removal / cancel")
                                    }
                                }
                                NSApp.terminate(nil)
                            }
                        }
                    }
                    #elseif RENDER_TEST
                    if case .refresh = command {
                        startupResult?(history.current?.id ?? "",visualPage,snapshot != nil,issue)
                    }
                    #endif
                }
                do {
                    switch command {
                    case .afterEdit(let scope): await reloadAfterEdit(scope)
                    case .refresh:
                        rememberReader()
                        snapshot = nil
                        connectionIssue = nil
                        try updateLibrary(.load(workspace))
                        if guideOnLoad {
                            guideOnLoad = false
                            if library.spaces.isEmpty && workspace.isEmpty {setup = true;return}
                        }
                        if !workspace.isEmpty {
                            let previous = history.current?.id
                            history = try readHistory()
                            if let id = history.current?.id, previous != id {
                                restoreComposer(history)
                                if let session = library.current {
                                    let cached = try notebook.savedPages(session,history:history)
                                    visuals = cached.entries
                                    visualPage = cached.active
                                }
                            }
                        }
                        #if !RENDER_TEST && !APP_RESTART_TEST
                        await maintainBackup()
                        #endif
                        remoteHosts = (try? await rex.hosts()) ?? []
                        let result:Snapshot
                        do {
                            if let folder = library.remote {result = try await rex.connectRemote(folder)}
                            else if let session = library.current {
                                result = try await rex.connectWorkspace(store:notebook,session:session,opening:opening)
                            } else {result = try await rex.connectWorkspace()}
                        } catch {
                            connectionIssue = error.localizedDescription
                            throw error
                        }
                        try history.alternative?.validate(host:result.host,workspace:workspace)
                        snapshot = result
                        guard !workspace.isEmpty,let session = library.current else { return }
                        let saved = try notebook.readerState(session,host:result.host,branch:history.current?.id,worktree:history.alternative?.id)
                        if let saved {
                            let pages = saved.pages(in:history.messages)
                            visuals = pages.entries
                            visualPage = pages.active
                            showingDiff = saved.diff
                            filesVisible = saved.visible
                            changesOnly = saved.changesOnly
                            expanded = Set(saved.expanded.map{root.appendingPathComponent($0).path})
                        }
                        try await reloadTree(result)
                        if showingDiff || !changedFiles.isEmpty {await refreshChanges()}
                        readerSession = session.id
                        if let saved,!saved.path.isEmpty {
                            let target = root.appendingPathComponent(saved.path)
                            do {
                                try await load(target,diff:saved.diff)
                                wide = saved.restoreSplit(shownText,hasRows:!comparison.isEmpty)
                                splitSelection = saved.restoredSelection(shownText,rows:comparison)
                                if wide,saved.splitSelection != nil,splitSelection == nil {
                                    issue = "以前の選択範囲を復元できません。行を選び直してください。"
                                }
                                if saved.matches(shownText) {
                                    readerOffset = CGPoint(x:saved.x,y:saved.y)
                                    if let range = saved.range(in:shownText) {selection = TextSelection(range:range)}
                                } else if saved.selection != nil || saved.splitSelection != nil {issue = "内容が変わったため、以前の選択範囲は解除しました。"}
                            } catch {
                                fileURL = nil; filename = ""; selection = nil; changes = ""; bodyText = ""
                                comparison = []; wide = false; filesVisible = true
                                throw error
                            }
                        } else if let fileURL {
                            if saved == nil {
                                self.fileURL = nil; filename = ""; selection = nil; changes = ""; bodyText = ""
                                comparison = []; wide = false; filesVisible = true
                            } else {try await load(fileURL,diff:showingDiff)}
                        }
                    case .visit(let dir):
                        if expanded.remove(dir.path) != nil { return }
                        guard let snapshot else { return }
                        listing[dir.path] = try await entries(dir,block:snapshot.block)
                        expanded.insert(dir.path)
                    case .source(let link,let scope):
                        guard scope == referenceScope,let snapshot else {throw Failure("図の参照先が変わりました。")}
                        let result = try await rex.diagramContent(link,root:root,folder:library.remote,snapshot:snapshot,scope:scope)
                        guard scope == referenceScope,self.snapshot?.sameTerminal(as:snapshot) == true else {
                            throw Failure("図の参照先が変わりました。")
                        }
                        display(result)
                        if let start = link.lines?.lowerBound,let range = result.selected {
                            if link.excerpt == nil {
                                issue = "図に照合用の抜粋がないため、現在の行番号で表示しています。"
                            } else {
                                let actual = result.body[..<range.lowerBound].reduce(1){$0 + ($1.isNewline ? 1 : 0)}
                                if actual != start {issue = "図の "+String(start)+" 行目のコードは現在 "+String(actual)+" 行目にあります。"}
                            }
                        }
                        visualPage = 0
                        filesVisible = false
                        wide = false
                        focusOutput(true)
                        if link.diff {await refreshChanges()}
                    case .read(let file):
                        focusOutput(true)
                        try await load(file,diff:showingDiff)
                        if compactTree { filesVisible = false }
                    case .switchPage(let diff,let expand):
                        focusOutput(true)
                        wide = false
                        visualPage = 0
                        if diff {await refreshChanges()}
                        if !diff && changedFiles.contains(where:{$0.path == filename && $0.removed}) {
                            fileURL = nil; filename = ""; selection = nil; wide = false
                            changes = ""; comparison = []; bodyText = ""; showingDiff = false
                        } else if let fileURL { try await load(fileURL,diff:diff) }
                        else { showingDiff = diff }
                        if expand {
                            wide = diff && !comparison.isEmpty
                            if !wide {issue = "左右に比較できる差分がありません。"}
                        }
                    default: break
                    }
                } catch { issue = error.localizedDescription }
            }
        }
    }

    @ViewState private var compactTree = false

    private func reloadTree(_ result:Snapshot) async throws {
        var fresh = [root.path: try await entries(root,block:result.block)]
        for path in expanded.sorted() {
            let dir = URL(fileURLWithPath:path,isDirectory:true)
            guard fresh[dir.deletingLastPathComponent().path]?.contains(where: { $0.name == dir.lastPathComponent && $0.file != true }) == true else { continue }
            fresh[path] = try await entries(dir,block:result.block)
        }
        listing = fresh
        expanded.formIntersection(fresh.keys)
    }

    private func reloadAfterEdit(_ scope:ReferenceScope) async {
        guard scope == referenceScope,let previous = snapshot else {return}
        func warn(_ message:String) {
            issue = [issue,message].filter{!$0.isEmpty}.joined(separator:"\n")
        }
        do {
            let current:Snapshot
            if let folder = library.remote {current = try await rex.connectRemote(folder)}
            else {current = try await rex.connect()}
            guard current.sameTerminal(as:previous),
                  scope == referenceScope else {throw Failure("Takt Server の接続先が変わりました。")}
            try history.alternative?.validate(host:current.host,workspace:workspace)
            try await reloadTree(current)
        } catch {
            snapshot = nil
            listing = [:]
            changedFiles = []
            selection = nil
            warn("編集後の作業場所を確認できません。表示内容は更新されていません。再接続してください。")
            return
        }
        await refreshChanges()
        if !statusError.isEmpty {warn(statusError)}
        guard let file = fileURL else {return}
        let original = shownText
        let priorSelection = selection,offset = readerOffset
        do {
            try await load(file,diff:showingDiff)
            if original.utf8.elementsEqual(shownText.utf8) {
                selection = priorSelection
                readerOffset = offset
            } else if priorSelection != nil {
                warn("編集で内容が変わったため、選択範囲を解除しました。")
            }
        } catch {
            selection = nil;fileURL = nil;filename = "";changes = "";bodyText = "";comparison = []
            filesVisible = true;wide = false
            warn("編集後にファイルを開けません。ファイル一覧から選び直してください。")
        }
    }

    private func refreshChanges() async {
        changedFiles = []
        statusError = ""
        guard let snapshot,!workspace.isEmpty else {return}
        do {
            changedFiles = try await rex.changes(root:root,folder:library.remote,session:snapshot.session)
        } catch {statusError = "Git の変更一覧を取得できません。"}
    }

    private func load(_ file:URL,diff:Bool) async throws {
        guard let snapshot else {throw Failure("Takt Server に再接続してください。")}
        guard library.remote != nil || workspace.hasPrefix("/") else {throw Failure("ローカルパスを確認できません。")}
        let result = try await rex.readerContent(file,diff:diff,root:root,folder:library.remote,snapshot:snapshot)
        display(result)
    }

    private func display(_ result:Rex.ReaderContent) {
        let file = result.file,diff = result.diff,selectedRange = result.selected
        let text = diff ? "" : result.body,patch = diff ? result.body : ""
        selection = nil
        readerOffset = .zero; readerRevision = UUID()
        bodyText = text
        if let selectedRange {selection = TextSelection(range:selectedRange)}
        if fileURL != file || !changes.utf8.elementsEqual(patch.utf8) {splitSelection = nil}
        comparison = PatchRow.parse(patch)
        if comparison.isEmpty { wide = false }
        changes = patch
        showingDiff = diff
        fileURL = file
        filename = file.pathComponents.dropFirst(root.pathComponents.count).joined(separator:"/")
    }

    #if RENDER_TEST
    @ViewState private var demo = true
    #else
    @AppStorage("takt.demo.v03") private var demo = true
    #endif
    @ViewState private var tab = 1
    @ViewState private var branch = 0
    @ViewState private var wide = false
    @ViewState private var splitNavigationRevision = 0
    @ViewState private var splitSelection:PatchSelection?
    private var splitReference:ContextTray.Item? {
        guard wide,showingDiff,let pair = splitSelection?.splitRows(path:filename,rows:comparison) else {return nil}
        let source = QuoteSource(path:filename,diff:true,content:changes,selectedLines:pair.lines)
        return .init(text:pair.text,pinned:false,source:source)
    }
    private var splitVoice:some View {
        HStack(spacing:14) {
            Text(recipient+" · 選択した行について話す").font(.callout)
            VoiceBar(accent:accent,target:voiceTarget,unavailable:busy || splitReference == nil || history.current == nil,
                     feedback:feedback,locked:$recordingLocked,references:{
                recentReferences.capture(in:referenceScope,selection:splitReference,tray:tray,terminal:nil)
            },finish:{target,result,context in
                guard target.scope == referenceScope else {return}
                recoveredTarget = nil
                recoveredSpeech = ""
                let text = result.text
                guard wide,let context,context.scope == referenceScope,context.tray == tray,target == voiceTarget,
                      let original = context.selection,original == splitReference else {
                    recoveredSpeech = text
                    issue = "比較中の差分が変わりました。選択し直してください。"
                    return
                }
                if let problem = result.issue {
                    recoveredTarget = target
                    recoveredSpeech = text
                    issue = problem
                    return
                }
                transcribed(target,result,context)
                if NumberedSelection.edit(text) != nil || NumberedSelection.explanation(text) != nil || !issue.isEmpty {return}
                if context.candidates(text) == nil {perform(.citeReference(original))}
                wide = false
            })
        }.padding(12).frame(maxWidth:680).lens(16)
    }
    @ViewState private var collapsed = Set<String>()
    @ViewState private var demoSession = 0
    private let samples = ["曲送りの修正","キューの境界テスト","音量の正規化","UI プレビュー","音声入力の検証"]
    private var dark:Bool {scheme == .dark}
    private var title:String {
        if !demo { return machine+" / " + (workspace.isEmpty ? "未選択" : root.lastPathComponent) }
        return (demoSession < 3 ? "Remote · devbox / " : "Local · MacBook Air / ") + (demoSession == 2 ? "Mixer" : demoSession == 4 ? "Studio" : "Sonata")
    }
    private func panel<V:View>(@ViewBuilder _ content:()->V) -> some View {
        content().frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(dark ? Color(rgb:0x23252c) : .white,in:RoundedRectangle(cornerRadius:17))
            .clipShape(RoundedRectangle(cornerRadius:17))
    }
    private var adaptiveWorkspace:some View {
        GeometryReader { geo in
            let compact = geo.size.width < 850
            let side:CGFloat = !compact && sidebar ? min(206+max(0,bodySize-13)*6,geo.size.width*0.215) : 0
            let width = geo.size.width-side-(compact ? 20:30)
            VStack(spacing:6) {
                if compact {
                    Picker("表示",selection:$showOutput) {
                        Text("会話").tag(false)
                        Text("コード・Diff・図解").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(width:310)
                        .disabled(recordingLocked).padding(.top,5)
                }
                HStack(spacing:0) {
                    if !compact && sidebar { navigation.frame(width:side).transition(.move(edge:.leading)) }
                    panel {
                        if demo {
                            if demoSession == 0 {
                                DemoConversation(bodySize:bodySize,accent:accent,tab:Binding(get:{tab},set:{tab=$0;focusOutput(true)}),branch:$branch)
                            } else {ContentUnavailableView(samples[demoSession],systemImage:"bubble.left",description:Text("デモのサンプルです。「曲送りの修正」で分岐と合流を試せます。"))}
                        } else {
                            journal(compact:geo.size.height < (compact ? 580:540) + max(0,bodySize-13)*18 || running != nil)
                        }
                    }.frame(width:compact ? width:width*0.53)
                     .frame(width:compact && showOutput ? 0:nil).clipped()
                     .allowsHitTesting(!compact || !showOutput).accessibilityHidden(compact && showOutput)
                    Spacer().frame(width:compact ? 0:10)
                    panel {
                        if demo {
                            if demoSession == 0 {DemoReader(bodySize:bodySize,accent:accent,size:codeSize,tab:$tab,branch:$branch,wide:$wide)}
                            else {Button("曲送りの修正に戻る"){demoSession=0}}
                        } else {reader.disabled(recordingLocked)}
                    }.frame(width:compact ? width:width*0.47)
                     .frame(width:compact && !showOutput ? 0:nil).clipped()
                     .allowsHitTesting(!compact || showOutput).accessibilityHidden(compact && !showOutput)
                }
            }.padding(.horizontal,10).padding(.bottom,10)
            .overlay(alignment:.leading) {
                if compact && drawer {
                    ZStack(alignment:.leading) {
                        Color.black.opacity(0.28).onTapGesture {withAnimation(reduceMotion ? nil:.default){drawer=false}}
                        navigation.frame(width:260)
                            .background((dark ? Color(rgb:0x272c3b):Color(rgb:0xf1f3fa)).opacity(0.97),in:RoundedRectangle(cornerRadius:17))
                            .shadow(color:.black.opacity(0.18),radius:12,x:4,y:3)
                            .padding(8).transition(.move(edge:.leading))
                    }
                }
            }
            #if RENDER_TEST
            .onAppear {
                testNavigation? { intent in
                    execute(intent,"")
                    return showOutput
                }
            }
            #endif
            .onChange(of:compact,initial:true){_,value in
                compactWindow = value
                if !value {drawer = false}
            }
            .onChange(of:demoSession){_,_ in focusOutput(false)}
        }
    }
    private var workspaceContent:some View {
        VStack(spacing:0) {
            HStack(spacing:12) {
                Button {withAnimation(reduceMotion ? nil : .default) {if compactWindow {drawer.toggle()} else {sidebar.toggle()}}} label:{
                    Image(systemName:"sidebar.left").font(.system(size:18)).foregroundStyle(accent)
                        .frame(width:35,height:32).background(accent.opacity(0.16),in:RoundedRectangle(cornerRadius:10))
                }.help("サイドバー").disabled(compactWindow && recordingLocked)
                HStack(spacing:4) {
                    Text(title+" /").foregroundStyle(.secondary)
                    Text(demo ? samples[demoSession] : (library.current.map {library.sessionLabel($0)} ?? "未選択")).fontWeight(.semibold)
                }.lineLimit(1).truncationMode(.middle)
                Spacer()
                if !demo {
                    if busy { ProgressView().controlSize(.small) }
                    Button("接続ガイド",systemImage:"point.3.connected.trianglepath.dotted"){setup=true}
                        .labelStyle(.iconOnly).help("接続ガイド").disabled(busy || recordingLocked)
                    Button("更新",systemImage:"arrow.clockwise"){perform(.refresh)}.keyboardShortcut("r").labelStyle(.iconOnly)
                    Button("フォルダ",systemImage:"folder.badge.plus"){perform(.choose)}.keyboardShortcut("o").labelStyle(.iconOnly)
                }
                if let tag = updates.available,!busy,!recordingLocked {
                    Button("更新 "+tag){section=5;preferences=true}.foregroundStyle(accent)
                }
                Button(demo ? "デモ  ·  実データへ" : "デモを見る") {
                    wide=false; focusOutput(false);demo.toggle()
                }.disabled(busy || recordingLocked).font(.caption).foregroundStyle(accent).padding(8).lens(10)
            }.buttonStyle(.plain).padding(.leading,82).padding(.trailing,16).frame(height:58)
              .focusedSceneValue(\.operationFocus,operationHandler)
              .background(dark ? Color(rgb:0x17181e) : Color(rgb:0xf2f4fa))
            if wide && !demo && showingDiff && !comparison.isEmpty {
                VStack {
                    HStack {
                        Button("← 戻る"){execute(.closeDiff,"")}.keyboardShortcut(.cancelAction).disabled(recordingLocked)
                        Spacer()
                        Text(filename).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        let current = splitReference
                        if let lines = current?.source?.selectedLines {
                            Text(lines.isEmpty ? "読み取り専用" : "作業ツリー "+String(lines.count)+" 行")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        replaceControl(current)
                    }
                    panel {
                        Comparison(rows:comparison,size:codeSize,accent:accent,path:filename,cite:{perform(.citeDiff($0))},selection:$splitSelection,pin:{perform(.citeDiff($0,pinned:true))},navigationRevision:splitNavigationRevision)
                    }.disabled(recordingLocked)
                    if splitSelection != nil {splitVoice}
                }.padding()
            } else if wide && demo {
                VStack {
                    HStack {Button("← 戻る"){wide=false}.keyboardShortcut(.cancelAction);Spacer();Text("Player.swift");Spacer()}
                    HStack {
                        panel {CodeSheet(text:Sample.before,diff:false,size:codeSize,accent:accent).padding()}
                        panel {CodeSheet(text:Sample.after,diff:false,size:codeSize,accent:accent).padding()}
                    }
                }.padding()
            } else {
                adaptiveWorkspace
            }
            if !demo && !issue.isEmpty {
                HStack {
                    if snapshot == nil && library.current != nil && issue == connectionIssue {
                        Image(systemName:"bolt.horizontal.circle").foregroundStyle(.secondary)
                        VStack(alignment:.leading,spacing:3) {
                            Text("Takt Server 未接続 · 保存済みの履歴を表示中").fontWeight(.medium)
                            if issue != "Takt Server 未接続" {
                                Text(verbatim:issue).font(.callout).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(2).help(issue)
                            }
                        }
                    } else {Text(verbatim:issue).textSelection(.enabled)}
                    if !recoveredSpeech.isEmpty {
                        Text(verbatim:recoveredSpeech).textSelection(.enabled).lineLimit(4)
                        if let target = recoveredTarget,target == voiceTarget {
                            Button("下書きに追加"){
                                guard let restored = try? target.appending(recoveredSpeech,to:voiceTarget) else {return}
                                draft = restored
                                recoveredSpeech = ""; recoveredTarget = nil; issue = ""
                                wide = false
                            }.disabled(busy || recordingLocked)
                        }
                    }
                    Spacer()
                    if snapshot == nil && library.current != nil && issue == connectionIssue {
                        if library.remote == nil {
                            Button("端末を選び直す"){setup = true}.disabled(busy || recordingLocked)
                        }
                        Button("再接続"){perform(.refresh)}.disabled(busy || recordingLocked)
                    }
                    Button("閉じる"){issue="";recoveredSpeech=""}
                }.padding(10)
            }
        }.background(LinearGradient(colors:dark ? [Color(rgb:0x2b3144),Color(rgb:0x191b22)] : [Color(rgb:0xdfe5f7),Color(rgb:0xf1f2f6)],startPoint:.topLeading,endPoint:.bottomTrailing))
            .font(.system(size:bodySize))
            .disabled(wake.paused)
            .overlay(alignment:.top) {
                if wake.paused {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("復帰後の Takt Server 接続を確認中…")
                        if running != nil {Button("中断"){running?.cancel()}}
                    }.padding(10).background(.regularMaterial,in:Capsule())
                }
            }
    }
    var body:some View {
        workspaceContent
            .focusedSceneValue(\.taktNavigation, navigationHandler)
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.willSleepNotification)){_ in beforeSleep()}
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.didWakeNotification)){_ in
                if !demo || wake.paused {wake = .checking(UUID())}
            }
            .task(id:wake) {
                if case .checking(let token) = wake {await checkAfterWake(token)}
            }
            .task(id:terminalReference?.text) {
                guard let item = terminalReference else {return}
                let scope = referenceScope
                do {try await Task.sleep(for:.milliseconds(300))} catch {return}
                if !recordingLocked,scope == referenceScope,item == terminalReference {
                    recentReferences.remember(item,in:scope)
                }
            }
            .task(id:selection) {
                do {try await Task.sleep(for:.milliseconds(300))} catch {return}
                if !busy {
                    rememberReader()
                    if !demo,!recordingLocked,let item = selectedReference {recentReferences.remember(item,in:referenceScope)}
                }
            }
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)){_ in rememberReader()}
            .onChange(of:recordingLocked){_,locked in if !locked {refreshAfterEditing()} else if compactWindow && !wide {focusOutput(false)}}
            .onChange(of:wide){_,expanded in
                if !expanded {splitSelection = nil}
                if !busy {rememberReader()}
            }
            .onChange(of:splitSelection){_,_ in if wide && !busy {rememberReader()}}
            .onChange(of:visualPage){_,page in if page != 3 {previewPointer = nil};updateVisualHistory();if !busy {rememberReader()}}
            .onChange(of:history.current){_,_ in updateVisualHistory()}
            .onChange(of:filesVisible){_,visible in if !visible {resetFileReferences()};if !busy {rememberReader()}}
            .onChange(of:changesOnly){_,_ in if !busy {rememberReader()}}
            .onChange(of:readerOffset){_,_ in if !busy {rememberReader()}}
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
                base = NSFont.preferredFont(forTextStyle:.body).pointSize
            }
            .onChange(of:referenceScope){_,_ in
                recoveredSpeech = ""
                recoveredTarget = nil
                previewPointer = nil
                recentReferences = RecentReferences()
                referenceChoice = nil
                showQuotes = false
                terminalReference = nil
                resetFileReferences()
            }
            .sheet(item:$reviewingFiles){mode in
                FileReferencePanel(files:$fileReferences,initialMode:mode,load:{files,mode in
                    guard let snapshot else {throw Failure("Takt Server に接続してください。")}
                    let scope = referenceScope
                    let items = try await rex.fileQuotes(files,mode:mode,root:root,remote:library.remote,expected:snapshot)
                    guard scope == referenceScope else {throw Failure("作業場所が変わりました。")}
                    return items
                }){items in
                    guard !busy,!recordingLocked else {return}
                    for item in items {perform(.citeReference(item))}
                    resetFileReferences()
                }
            }
            .sheet(item:$referenceChoice){choice in
                ReferencePicker(choice:choice){item in
                    if choice.scope == referenceScope {perform(.citeReference(item))}
                }
            }
            .sheet(isPresented:$setup,onDismiss:{
                if let target = chosen {chosen = nil;perform(.library(target.action),opening:target)}
                else if workspace.isEmpty {perform(.refresh)}
            }) {SetupGuide(preferred:library.remote == nil ? snapshot:nil,currentPath:library.remote == nil ? library.current?.path:nil){chosen=$0}}
            .sheet(item:$remotePicker){host in
                RemotePicker(host:host,rex:rex){folder in perform(.library(.remote(folder)))}
            }
            .sheet(item:$proposal){plan in
                AlternativeDialog(plan:plan){perform(.alternative(plan))}
            }
            .sheet(item:$libraryPrompt){dialog in
                LibraryDialog(prompt:dialog,library:library){perform(.library($0))}
            }
            .sheet(item:$reviews.current){change in
                ReviewPanel(change:change,codeSize:codeSize,accent:accent){allow in reviews.decide(change.id,allow && !wake.paused && snapshot != nil)}.id(change.id).disabled(wake.paused)
            }
            .sheet(item:$pending,onDismiss:{
                guard let (source,scope) = pendingSource else {return}
                pendingSource = nil
                guard !busy,!wake.paused,!recordingLocked,scope == referenceScope else {
                    issue = "引用元の接続先または会話が変わりました。もう一度確認してください。"
                    return
                }
                perform(.source(.init(path:source.path,diff:source.diff),scope))
            }){ request in
                ConfirmQuestion(question:request,rex:rex,revisit:{source in
                    guard let scope = request.origin,request.sources.contains(source) else {
                        issue = "引用元を確認できません。"
                        return
                    }
                    pendingSource = (source,scope)
                }){include,visual,editing,persist,model in
                    var confirmed = request
                    confirmed.persist = persist
                    confirmed.model = model
                    perform(.send(confirmed,include,visual,editing))
                }.disabled(wake.paused)
            }
            .tint(accent).sheet(isPresented:$preferences){settingsPanel}
            .task {
                #if !RENDER_TEST && !APP_RESTART_TEST
                if let source = UserDefaults.standard.string(forKey:"updates.source") {
                    await updates.check(source,automatic:true)
                }
                #endif
            }
            .task(id:demo) {
                if demo {return}
                #if APP_RESTART_TEST
                sidebar = false // Keep local Rex labels out of fixture captures.
                await RestartFixture.prepare(rex)
                #endif
                guideOnLoad = true
                perform(.refresh)
            }
    }

    private func group<V: View>(_ name:String,key:String,@ViewBuilder content:()->V) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Button {
                if collapsed.contains(key) {collapsed.remove(key)} else {collapsed.insert(key)}
            } label:{
                HStack(spacing:11) {
                    Image(systemName:collapsed.contains(key) ? "chevron.right":"chevron.down").font(.system(size:9))
                    Text(name).font(.system(size:bodySize,weight:.semibold)).lineLimit(2).fixedSize(horizontal:false,vertical:true)
                }.frame(maxWidth:.infinity,alignment:.leading).frame(minHeight:31).contentShape(Rectangle())
            }
            if !collapsed.contains(key) {
                content().padding(.leading,16).overlay(alignment:.leading){Rectangle().fill(.secondary.opacity(0.18)).frame(width:1).padding(.leading,3)}
            }
        }
    }
    private func sampleRows(_ range:ClosedRange<Int>) -> some View {
        VStack(spacing:1) {
            ForEach(range,id:\.self){ n in
                Button {demoSession=n} label:{
                    HStack(spacing:6) {
                        Image(systemName:demoSession==n ? "smallcircle.filled.circle":"circle").font(.caption)
                        Text(samples[n]).lineLimit(2).fixedSize(horizontal:false,vertical:true)
                    }.foregroundStyle(demoSession==n ? accent : .primary)
                        .padding(.horizontal,6).frame(maxWidth:.infinity,alignment:.leading).frame(minHeight:35)
                        .contentShape(Rectangle()).background {if demoSession==n {Color.clear.lens(10)}}
                }
            }
        }
    }
    private var navigation:some View {
        VStack {
            FollowingScroll(selection:demo ? nil:library.current?.id) {
                VStack(alignment:.leading,spacing:16) {
                    if demo {
                        group("Remote · devbox",key:"dev"){
                            group("Sonata",key:"dev1"){sampleRows(0...1)}
                            group("Mixer",key:"dev2"){sampleRows(2...2)}
                        }
                        group("Local · MacBook Air",key:"local"){
                            group("Sonata",key:"local1"){sampleRows(3...3)}
                            group("Studio",key:"local2"){sampleRows(4...4)}
                        }
                    } else {
                        SideTree(library:library,size:bodySize,accent:accent,
                            choose:{perform(.choose)},request:{libraryPrompt=$0},
                            apply:{perform(.library($0))},hosts:remoteHosts,chooseRemote:{remotePicker=$0}).disabled(busy || recordingLocked)
                        if let snapshot {group("Takt Server 接続情報",key:"rex"){
                            ForEach(snapshot.sessions){Text($0.label).lineLimit(1)}
                            Text("登録済みリモート  \(remoteHosts.count) 件").font(.caption)
                        }}
                    }
                }.padding(.top,10)
            }
            HStack {
                Text(demo ? "∿  サンプル表示" : snapshot == nil ? "未接続" : library.remote == nil ? "● Takt Server · Local":"● Rex · Remote").font(.caption)
                Spacer()
                Button("設定",systemImage:"gearshape.fill"){preferences=true}.labelStyle(.iconOnly).font(.title3).disabled(recordingLocked || busy)
            }.foregroundStyle(.secondary).padding(9)
        }.padding(.horizontal,9).padding(.bottom,8).buttonStyle(.plain)
    }
    @ViewState private var section = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var operationHandler:OperationFocusKey.Value? {
        guard !demo,!busy,!recordingLocked else {return nil}
        return {focusOperations()}
    }
    private func focusOperations() {
        guard !busy,!recordingLocked,!wake.paused,!demo,NSApp.keyWindow?.sheetParent == nil,NSApp.keyWindow?.attachedSheet == nil else {return}
        wide=false
        drawer=false
        focusOutput(false)
        if !operating {toggleDestination()}
        DispatchQueue.main.async {composerFocused=true}
    }
    private var commandPanel:some View {
        let text = operationDraft
        let scope = referenceScope
        return CommandInput(confirmTick:confirmTick,cancel:{reviewingOperation=false;composerFocused=true},
            queryJev:jevEnabled && operation?.intent == .unknown,
            hints:OperationHints(filesVisible:filesVisible,hasFile:fileURL != nil,
                inBranch:history.parent != nil,hasSelection:selectedReference != nil,
                hasDiff:showingDiff ? !comparison.isEmpty:nil),
            spokenSeed:spokenOperation,input:text,result:operation?.intent ?? .unknown,
            library:library,hosts:remoteHosts,history:history,tree:operationTree){intent,target in
            guard operating,reviewingOperation,!recordingLocked,!busy,!wake.paused,
                  text == operationDraft,scope == referenceScope else {return}
            reviewingOperation=false
            operationDraft=""
            spokenOperation=nil
            execute(intent,target)
        }
    }
    @ViewState private var reviewingMerge = false
    private var navigationHandler:NavigationKey.Value? {
        guard !demo,!busy,!recordingLocked,!preferences,!setup else {return nil}
        return {intent in
            guard let window = NSApp.keyWindow,window.sheetParent == nil,window.attachedSheet == nil,
                  !demo,!preferences,!setup else {return}
            execute(intent,"")
        }
    }
    private func execute(_ intent:TaktIntent,_ target:String) {
        let terminal = [.priorJob,.nextJob,.failedJob,.followJob].contains(intent)
        guard !wake.paused,(!busy || (terminal && running != nil)),!recordingLocked else {return}
        let request = OperationRequest(intent:intent)
        let tree = intent == .openFile || intent == .openFolder ? operationTree : []
        if request.needsTarget && !request.targets(library,hosts:remoteHosts,history:history,tree:tree).contains(where:{$0.id==target}) {
            issue = "対象が変わりました。もう一度選んでください。"
            return
        }
        switch intent {
        case .revealBranch,.foldBranch:
            guard let node = history.current else {return}
            wide = false
            if intent == .revealBranch {
                perform(.navigate(.reveal(node)))
            } else {
                let id = history.branches.contains(where:{$0.parent == node.id}) ? node.id:node.parent
                guard !id.isEmpty else {issue = "折り畳める分岐がありません。";return}
                perform(.navigate(.fold(node,id,true)))
            }
            focusOutput(false)
            if compactJournal {showBranches = true}
        case .quotePartial:
            guard let excerpt = history.lastPartial else {issue = "この分岐に引用できる途中の回答はありません。";return}
            wide = false
            quoting = excerpt
        case .showReferences:
            guard !tray.items.isEmpty else {issue = "入力欄に引用はありません。";return}
            wide = false
            showQuotes = true
        case .previousBranch,.nextBranch:
            let outline = BranchOutline(history)
            guard let visible = outline.selection,
                  let id = NavigationStep.adjacent(outline.rows.map(\.id),current:visible,forward:intent == .nextBranch) else {return}
            wide = false
            perform(.navigate(.select(id)))
        case .previousSession,.nextSession:
            guard let current = library.current,
                  let id = NavigationStep.adjacent(library.children(current.space).map(\.id),current:current.id,
                                                   forward:intent == .nextSession) else {return}
            wide = false
            perform(.library(.select(id)))
        case .openFile,.openFolder:
            guard let item = tree.first(where:{$0.id == target}) else {return}
            let url = root.appendingPathComponent(item.path,isDirectory:!item.file)
            visualPage = 0
            wide = false
            if item.file {
                perform(.read(url))
            } else {
                focusOutput(true)
                filesVisible = true
                changesOnly = false
                if !expanded.contains(url.path) {perform(.visit(url))}
            }
        case .previousFile,.nextFile:
            guard snapshot != nil else {issue = "Takt Server に接続してください。";return}
            let paths = showingDiff && changesOnly ?
                changedFiles.map{root.appendingPathComponent($0.path).path} : treeRows.filter(\.isFile).map(\.id)
            guard let path = NavigationStep.adjacent(paths,current:fileURL?.path,forward:intent == .nextFile) else {return}
            visualPage = 0
            perform(.read(URL(fileURLWithPath:path,isDirectory:false)))
        case .settings: preferences=true
        case .fork,.forkExplore,.forkReview,.forkAlternative:
            guard let branch = history.current,let purpose = intent.forkPurpose,
                  let source = history.messages.last(where:{branch.id+"/"+$0.id == target}) else {
                issue = "分岐する発言がありません。";return
            }
            wide = false
            focusOutput(false)
            branchTitle = String(source.body.prefix(18))
            branchPurpose = purpose
            forkPoint = source
        case .returnToChild:
            guard let child = history.trail.next(in:history) else {issue = "この会話から戻れる分岐はありません。";return}
            wide = false
            perform(.navigate(.select(child.id)))
        case .parentBranch,.mainBranch,.openBranch:
            let destination:ThreadNode?
            if intent == .parentBranch {destination = history.parent}
            else if intent == .mainBranch {destination = history.branches.first{$0.parent.isEmpty}}
            else {destination = history.branches.first{$0.id == target}}
            guard let destination else {issue = "移動先の会話がありません。";return}
            wide = false
            if destination != history.current {perform(.navigate(.select(destination.id)))}
        case .mergeSource:
            guard let session = library.current else {return}
            do {
                let record = try notebook.mergeSnapshot(target,session:session)
                wide = false
                mergeSource = record
            } catch {issue = error.localizedDescription}
        case .mergeReview:
            guard let child = history.current,history.parent != nil,child.fork != child.head,!history.alreadyMerged
            else {issue = "親に合流できる新しい発言がありません。";return}
            wide = false
            reviewingMerge = true
        case .previousVisual,.nextVisual,.latestVisual:
            guard visualPage != 0,let active = visuals[visualPage] else {issue="図解か Preview を開いてください。";return}
            let key = VisualHistory.Entry.Key(message:active.0,artifact:active.1.id)
            let next = intent == .latestVisual ? visualHistory.entries.last : visualHistory.neighbor(key,offset:intent == .previousVisual ? -1:1)
            guard let next else {issue="この方向にほかの成果物はありません。";return}
            openVisual(next.item,message:next.id.message)
        case .diagram,.preview:
            wide = false
            focusOutput(true)
            visualPage = intent == .diagram ? 2 : 3
            if visuals[visualPage] == nil {
                for note in history.messages.reversed() where Harness(rawValue:note.role) != nil {
                    if let item = VisualReply(note.body).items.last(where:{$0.page == visualPage}) {
                        openVisual(item,message:note.id)
                        break
                    }
                }
            }
        case .files,.hideFiles:
            focusOutput(true)
            wide = false
            visualPage = 0
            if filesVisible != (intent == .files) {perform(.toggleFiles)}
        case .expandDiff:
            guard fileURL != nil else {issue = "比較するファイルを選んでください。";return}
            if showingDiff && !comparison.isEmpty {visualPage = 0;wide = true}
            else {perform(.switchPage(true,expand:true))}
        case .closeDiff: wide = false;focusOutput(true)
        case .toMemo,.toCodex,.toPi:
            guard history.current != nil else {issue="会話を開いてください。";return}
            wide = false
            focusOutput(false)
            chooseRecipient(intent == .toMemo ? "メモ":intent == .toCodex ? Harness.codex.rawValue:Harness.pi.rawValue)
        case .editLines:
            guard let lines = NumberedSelection.edit(target) else {issue = "修正する行番号を指定してください。";return}
            do {try selectNumbered(lines,question:voiceTarget.appending(target,to:voiceTarget),editing:true)}
            catch {issue = error.localizedDescription}
        case .selectLines,.explainLines:
            let explain = intent == .explainLines
            guard let lines = explain ? NumberedSelection.explanation(target) : NumberedSelection(target) else {
                issue = "行番号を指定してください。";return
            }
            do {try selectNumbered(lines,question:explain ? voiceTarget.appending(target,to:voiceTarget) : nil)}
            catch {issue = error.localizedDescription}
        case .previousDiffLine,.nextDiffLine,.extendDiffUp,.extendDiffDown,.selectHead,.selectWorktree:
            guard wide,showingDiff,!comparison.isEmpty else {issue = "差分を左右比較で開いてください。";return}
            do {
                splitSelection = try PatchSelection.navigate(intent,from:splitSelection,rows:comparison)
                splitNavigationRevision &+= 1
                issue = ""
            } catch {issue = error.localizedDescription}
        case .pinSelection where wide, .citeSelection where wide:
            guard let selection = splitSelection?.excerpt(path:filename,rows:comparison) else {
                issue = "左右比較で変更前か変更後の行番号を選んでください。"
                return
            }
            perform(.citeDiff(selection,pinned:intent == .pinSelection))
        case .pinSelection:
            guard history.current != nil else {issue="通常の会話表示で選択してください。";return}
            let active = pickingFiles && filesVisible && visualPage == 0 ? fileReferences.item:selectedReference
            let options = [active,terminalReference].compactMap{$0}.map{ContextTray.Item(text:$0.text,pinned:true,source:$0.source,preview:$0.preview)}
            if options.isEmpty {issue = "コード、差分、図解、プレビュー、ファイル、端末のいずれかを選択してください。"}
            else if options.count == 1 {perform(.citeReference(options[0]))}
            else {referenceChoice = ReferenceChoice(scope:referenceScope,items:options)}
        case .replaceCitation:
            guard wide || visualPage == 0,let item = wide ? splitReference : selectedReference else {
                issue = "コードか Diff の範囲を選んでください。";return
            }
            do {
                try tray.replaceOutdated(with:item)
                if wide {wide = false}
                recentReferences.remember(item,in:referenceScope)
            } catch {issue = error.localizedDescription}
        case .citeSelection:
            if !wide,visualPage == 2 || visualPage == 3 {
                guard let item = selectedReference else {issue = visualPage == 3 ? "プレビューで範囲を選択してください。":"図解の「流れ」で処理を選んでください。";return}
                perform(.citeReference(item))
                return
            }
            guard !wide,visualPage == 0,!selected.isEmpty else {issue = "コードか差分で引用する範囲を選んでください。";return}
            perform(.attach)
        case .priorJob,.nextJob,.failedJob,.followJob:
            do {
                let next = try executionLog.jobSelection(intent,pinned:terminalPin)
                focusOutput(true)
                terminalPin = next
                terminalExpanded = true
                wide = false
                issue = ""
            } catch {issue = error.localizedDescription}
        case .failedCommand:
            guard let id = history.lastFailedCommandRun else {
                issue = "この分岐に失敗が記録されたコマンドはありません。"
                return
            }
            revealCommand(id)
        case .conflictDiff:
            guard let snapshot else {issue = "Takt Server の接続を確認してください。";return}
            let paths = history.latestConflictFiles(host:snapshot.host,root:root.path,session:snapshot.session)
            guard var path = paths.first else {
                issue = "この分岐と接続先で確認できる競合はありません。"
                return
            }
            if visualPage == 0,showingDiff,let index = paths.firstIndex(of:filename) {
                path = paths[(index+1)%paths.count]
            }
            perform(.source(.init(path:path,diff:true),referenceScope))
        case .diff: perform(.switchPage(true))
        case .code: perform(.switchPage(false))
        case .stageReview,.commitReview:
            guard let snapshot,let branch = history.current,branch.parent.isEmpty,!workspace.isEmpty else {
                issue = "接続済みのメイン会話でコミットを確認してください。";return
            }
            wide = false
            var paths = [String]()
            if intent == .stageReview {
                paths = pickingFiles ? fileReferences.paths : (filename.isEmpty ? []:[filename])
                guard !paths.isEmpty,visualPage == 0 else {issue = "対象ファイルを選択してください。";return}
            }
            commitTarget = CommitTarget(staging:paths,root:root,folder:library.remote,host:snapshot.host,session:snapshot.session,block:snapshot.block)
        case .refresh: perform(.refresh)
        case .newSpace:
            if target == "local" {perform(.choose)}
            else if let host = remoteHosts.first(where:{"remote:"+$0.id==target}) {remotePicker=host}
        case .openSession:perform(.library(.select(target)))
        case .removeSession:
            guard let item = library.sessions.first(where:{$0.id==target && !$0.deleted}),
                  let space = library.spaces.first(where:{$0.id == item.space && !$0.deleted}) else {return}
            libraryPrompt = .remove(.session(item),space.display+" / "+library.sessionLabel(item))
        case .newSession,.removeSpace:
            guard let space = library.spaces.first(where:{$0.id == target && !$0.deleted}) else {return}
            if intent == .newSession {libraryPrompt = .create(space)}
            else {libraryPrompt = .remove(.workspace(space.id,library.children(space.id)),space.display)}
        case .unknown: break
        }
    }
    @StateObject private var updates = UpdateMonitor()
    @AppStorage("trash.expire") private var collectExpired = false
    @AppStorage("backup.daily") private var dailyBackup = true
    @ViewState private var backupWorking = false
    @ViewState private var lastBackupDay = -1
    private func resetAfterRestore() {
        collectExpired = false
        readerSession = ""; readerOffset = .zero
        demo = true
        wide = false
        workspace = ""
        library = Library()
        snapshot = nil
        remoteHosts = []
        history = History()
        executionLog = ExecutionLog()
        listing = [:]; expanded = []; drafts = [:]; visuals = [:]
        comparison = []; visualPage = 0
        tray = ContextTray(); draft = ""; recoveredSpeech = ""; issue = ""
        selection = nil; fileURL = nil; filename = ""; bodyText = ""; changes = ""
        lastBackupDay = -1
    }
    private func maintainBackup() async {
        let day = Int(Date().timeIntervalSince1970/86400)
        guard dailyBackup,day != lastBackupDay else {return}
        let store = Backups(url:notebook.url)
        let settings = BackupPreferences(.standard)
        do {
            try await Task.detached(priority:.utility){try store.daily(settings)}.value
            lastBackupDay = day
        } catch {issue="自動バックアップに失敗しました。"+error.localizedDescription}
    }
    private var updateActivity:String? {
        if wake.paused {return "Takt Server 接続を照合中"}
        if recordingLocked {return "音声入力中"}
        if running != nil {return recipient+" が実行中"}
        if busy || backupWorking {return "処理中"}
        return nil
    }
    private var settingsPanel: some View {
        VStack(alignment:.leading,spacing:20) {
            HStack {
                Text("設定").font(.title2.bold())
                Spacer()
                Button("完了"){preferences = false}.keyboardShortcut(.defaultAction).disabled(backupWorking)
            }
            Picker("設定",selection:$section) {
                Text("外観").tag(0)
                Text("Jev API").tag(1)
                Text("Agent").tag(2)
                Text("音声").tag(3)
                Text("データ").tag(4)
                Text("更新").tag(5)
            }.pickerStyle(.segmented).labelsHidden().disabled(backupWorking)
            if section == 5 {
                ScrollView {
                    UpdatePanel(monitor:updates,activity:updateActivity){section=4}.padding(3)
                }.frame(height:345)
            } else if section == 4 {
                BackupPanel(store:Backups(url:notebook.url),working:$backupWorking,restored:resetAfterRestore)
                if let item = library.current {
                    Divider()
                    SessionPanel(session:item,database:notebook.url,working:$backupWorking){file in
                        preferences = false
                        perform(.library(.importCopy(item,file)))
                    }.disabled(busy || recordingLocked)
                }
            } else if section == 3 { ScrollView {VoiceHelp().padding(3)}.frame(height:345) } else if section == 1 { ScrollView {JevPreferences().padding(3)}.frame(height:345) } else if section == 2 { ScrollView {HarnessPreferences(rex:rex,remote:library.remote).id(library.remote?.key).padding(3)}.frame(height:345) } else {
            HStack {
                Text("アクセント")
                Spacer()
                ForEach(palette.indices,id:\.self) { i in
                    Button { colorIndex = i } label: {
                        Circle().fill(palette[i]).frame(width:25,height:25)
                            .overlay { if colorIndex == i { Image(systemName:"checkmark").foregroundStyle(.white).shadow(radius:2) } }
                    }.buttonStyle(.plain).accessibilityLabel(["青紫","青","翡翠","琥珀","ローズ"][i])
                }
            }
            HStack {
                Text("ガラスの光沢")
                Slider(value:$shine,in:0...1,step:0.05)
                Text(shine,format:.percent.precision(.fractionLength(0))).monospacedDigit().frame(width:46)
            }
            Stepper(value:$steps,in:-2...5) {
                Text("本文　" + (steps == 0 ? "システム標準" : "標準から " + String(format:"%+d",steps)) + "（\(Int(bodySize)) pt）")
            }
            Text("会話とメモの見え方").font(.system(size:bodySize+1))
            Toggle("コードと Diff も本文サイズに合わせる",isOn:$followText)
            if !followText {
                Stepper("コード  \(Int(fixedSize)) pt",value:$fixedSize,in:11...22)
            }
            Text("let title = \"Takt\"").font(.system(size:codeSize,design:.monospaced))
            HStack {
                Text("Takt  "+updates.installed).foregroundStyle(.secondary)
                Spacer()
                Button("初期値に戻す"){shine=0.45; colorIndex=0; steps=0; followText=true; fixedSize=13}
            }
            }
        }.padding(22).frame(width:470).tint(accent).interactiveDismissDisabled(backupWorking)
    }

    private var summaryService:MergeSummary? {
        guard let snapshot,let session = library.current else {return nil}
        return MergeSummary(rex:rex,connection:snapshot,root:root,folder:library.remote,notebook:notebook,session:session)
    }

    @ViewState private var compactJournal = false
    @ViewState private var showBranches = false
    @ViewState private var showQuotes = false
    private var branchControls:some View {
        VStack(alignment:.leading,spacing:10) {
            BranchTree(history:history,accent:accent,reviewMerge:{showBranches = false;execute(.mergeReview,"")},
                       recentChild:history.trail.next(in:history),revisit:{showBranches = false;execute(.returnToChild,"")}){action in
                if case .select = action {showBranches = false}
                perform(.navigate(action))
            }.disabled(busy || recordingLocked)
            if let node = history.current,!node.parent.isEmpty,library.remote == nil {
                if let tree = history.alternative {
                    Label("別案 · "+tree.destination.lastPathComponent,systemImage:"arrow.triangle.branch")
                        .lineLimit(1).truncationMode(.middle).help(tree.destination.path).font(.caption).foregroundStyle(accent)
                } else if let snapshot {
                    Button("別案用の作業ツリーを作成",systemImage:"arrow.triangle.branch") {
                        showBranches = false
                        proposal = Alternative(id:UUID().uuidString,host:snapshot.host,workspace:workspace,branch:node.id)
                    }.font(.callout).disabled(busy || recordingLocked)
                }
            }
        }
    }
    private func journal(compact:Bool) -> some View {
        VStack(alignment:.leading,spacing:compact ? 8:14) {
            if let branch = history.current {
                if compact {
                    HStack(spacing:10) {
                        Button {showBranches.toggle()} label:{
                            HStack(spacing:6) {
                                Image(systemName:"arrow.triangle.branch")
                                Text(verbatim:branch.title).lineLimit(1)
                                Image(systemName:"chevron.down").font(.caption)
                            }
                        }.help("会話ツリーを開く").popover(isPresented:$showBranches) {
                            branchControls.padding(12).frame(width:340)
                        }
                        Spacer(minLength:2)
                        if let child = history.trail.next(in:history) {
                            Button {execute(.returnToChild,"")} label:{Image(systemName:"arrow.right")}
                                .help("分岐へ進む · "+child.title).accessibilityLabel("分岐へ進む · "+child.title)
                        }
                        if let parent = history.parent {
                            Button {perform(.navigate(.select(parent.id)))} label:{Image(systemName:"arrow.left")}
                                .keyboardShortcut(.leftArrow,modifiers:[.command,.option]).help("親へ").accessibilityLabel("親へ")
                            Button {execute(.mergeReview,"")} label:{Image(systemName:"arrow.triangle.merge")}
                                .keyboardShortcut("m",modifiers:[.command,.option,.shift])
                                .disabled(branch.fork == branch.head || history.alreadyMerged)
                                .help("合流を確認").accessibilityLabel("合流を確認")
                        }
                    }.buttonStyle(.plain).foregroundStyle(accent).padding(8).lens(10)
                     .disabled(busy || recordingLocked)
                     .onAppear {compactJournal = true}
                     .onDisappear {showBranches = false;compactJournal = false}
                } else {branchControls}
            }
            ConversationScroll(initial:history.readingMessage,latest:history.messages.last?.id,jump:conversationJump,save:{ [branch = history.current, session = library.current] message in
                guard let branch,let session else {return}
                do {try notebook.saveConversationPosition(message,branch:branch,session:session)}
                catch {issue = error.localizedDescription}
            }) {
                if history.messages.isEmpty {
                    ContentUnavailableView(recipient == "メモ" ? "最初のメモ" : recipient+" に質問",systemImage:"quote.bubble",
                       description:Text("コードや差分を選択して引用できます。"))
                }
                LazyVStack(alignment:.trailing,spacing:12) {
                    ForEach(history.messages) { note in
                        VStack(alignment:.trailing,spacing:12) {
                            if note.role == "merge" {
                                Button("合流時の会話を開く",systemImage:"arrow.triangle.merge") {
                                    execute(.mergeSource,note.id)
                                }.buttonStyle(.plain).font(.caption).foregroundStyle(accent).disabled(busy || recordingLocked)
                            }

                            if Harness(rawValue:note.role) != nil {
                                Label(note.role,systemImage:"sparkle").foregroundStyle(accent).frame(maxWidth:.infinity,alignment:.leading)
                                VisualAnswer(reply:VisualReply(note.body),size:bodySize,codeSize:codeSize,accent:accent){item in
                                    openVisual(item,message:note.id)
                                }
                            } else if note.role == "instruction" {
                                InstructionMessage(text:note.body,accent:accent,size:bodySize)
                            } else if note.role == "status" {
                                Text(note.body).font(.callout).foregroundStyle(.secondary)
                            } else {
                            Text(note.body).font(.system(size:bodySize+1)).textSelection(.enabled).padding(.horizontal,14).padding(.vertical,10)
                                .background(accent.opacity(0.14),in:UnevenRoundedRectangle(topLeadingRadius:17,bottomLeadingRadius:17,bottomTrailingRadius:5,topTrailingRadius:17))
                                .frame(maxWidth:.infinity,alignment:.trailing)
                            }
                            if let run = history.runs[note.id] {
                                if let branch = history.current,note.origin == branch.id,run.outcome == "pending",!busy,!recordingLocked {
                                    if library.remote==nil,snapshot?.host==TaktLocal.identity,run.rexSession==snapshot?.session,branch.head==note.id {
                                        Button(run.agent+" の実行に再接続",systemImage:"arrow.triangle.2.circlepath"){reattach(run)}
                                            .help("Takt Server の同じ実行を確認します。質問は再送しません。")
                                    }
                                    RunDetails(run:run,live:false,closeInterrupted:{perform(.closeInterrupted(branch,run.id))})
                                } else {
                                    RunDetails(run:run,live:running != nil && note.id == history.current?.head)
                                }
                                if !run.draft.isEmpty,let excerpt = history.partialExcerpt(note.id) {
                                    Button("途中の回答を引用",systemImage:"quote.bubble") {quoting = excerpt}
                                        .font(.callout).disabled(busy || recordingLocked)
                                }
                                if run.recheckFailed,note.origin == history.current?.id,let snapshot {
                                    let scope = referenceScope
                                    ForEach(run.conflictFiles(host:snapshot.host,root:scope.root,session:snapshot.session),id:\.self) { path in
                                        Button("最新の Diff を開く · "+path,systemImage:"doc.text.magnifyingglass") {
                                            guard self.snapshot?.sameTerminal(as:snapshot) == true else {
                                                issue = "Takt Server の接続が変わりました。再接続してください。"
                                                return
                                            }
                                            perform(.source(.init(path:path,diff:true),scope))
                                        }.font(.callout).lineLimit(2).truncationMode(.middle)
                                            .disabled(busy || recordingLocked)
                                    }
                                }
                                if run.recovery != nil,note.origin == history.current?.id,
                                   history.current?.head == run.recoveryHead {
                                    Button(run.agent+" の保存済み回答を照合",systemImage:"arrow.triangle.2.circlepath"){
                                        recoverAnswer(run)
                                    }.disabled(busy || recordingLocked).help("元の実行結果だけを読み取ります。質問は再送しません。")
                                }
                            }
                            HStack(spacing:16) {
                                Button("引用",systemImage:"quote.bubble"){
                                    let excerpt = MessageExcerpt(note)
                                    if excerpt.text.isEmpty {issue = "図解や Preview を開いて要素を引用してください。"}
                                    else {quoting = excerpt}
                                }
                                Button("ここから分岐",systemImage:"arrow.triangle.branch") {
                                    branchTitle = String(note.body.prefix(18))
                                    branchPurpose = .ask
                                    forkPoint = note
                                }
                            }.buttonStyle(.plain).foregroundStyle(.secondary).font(.caption).disabled(busy || recordingLocked)
                            if running != nil,note.id == history.current?.head,!partial.isEmpty {
                                VStack(alignment:.leading,spacing:8) {
                                    Label(recipient,systemImage:"sparkle").fontWeight(.semibold).foregroundStyle(accent)
                                    Text(verbatim:partial).font(.system(size:bodySize+1)).lineSpacing(4)
                                        .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                                }.frame(maxWidth:.infinity,alignment:.leading)
                            }
                        }.background {
                            if conversationJump?.message == note.id {
                                RoundedRectangle(cornerRadius:14).fill(accent.opacity(0.12))
                            }
                        }.id(note.id)
                    }
                }.scrollTargetLayout()
            }
            .id(history.current?.id)
            .task(id:conversationJump) {
                guard let request = conversationJump else {return}
                do {try await Task.sleep(for:.seconds(2))} catch {return}
                if pendingJump == request {pendingJump = nil}
            }
            .transition(reduceMotion ? .identity:.asymmetric(insertion:.move(edge:goingBack ? .leading:.trailing),removal:.move(edge:goingBack ? .trailing:.leading)))
            .sheet(isPresented:$reviewingMerge) {
                if let source = history.current,let target = history.parent {
                    MergePanel(source:source,target:target,messages:history.messages,lastMergedHead:history.lastMergedHead,service:summaryService){body in
                        reviewingMerge = false
                        perform(.navigate(.merge(source,target,body)))
                    }
                }
            }
            .sheet(item:$mergeSource){record in
                MergeSourcePanel(snapshot:record,source:record.source(in:history)){
                    guard let node = record.source(in:history) else {return}
                    mergeSource = nil
                    execute(.openBranch,node.id)
                }.disabled(wake.paused || busy || recordingLocked)
            }
            .sheet(item:$commitTarget){target in
                Group {
                if target.staging.isEmpty {
                    CommitPanel(rex:rex,target:target,accent:accent,codeSize:codeSize){id in
                        perform(.refresh)
                        issue = "コミット完了 · "+id
                    }
                } else {
                    StagePanel(rex:rex,target:target,accent:accent,codeSize:codeSize){
                        resetFileReferences()
                        perform(.refresh)
                        issue = "ステージしました。コミットは別途確認してください。"
                    }
                }
                }.disabled(wake.paused)
            }
            .sheet(item:$quoting){excerpt in
                MessageQuotePanel(excerpt:excerpt,size:bodySize+1,accent:accent,fork:excerpt.partialRun == nil ? nil:{item in
                    guard let branch = history.current,history.partialExcerpt(excerpt.id)?.partialRun == excerpt.partialRun else {return}
                    perform(.navigate(.fork(branch,excerpt.id,"途中の回答 · "+String(excerpt.text.prefix(16)),.ask,partial:(excerpt,item.text))))
                }){item in
                    guard history.messages.contains(where:{$0.id == excerpt.id}) else {return}
                    perform(.citeReference(item))
                }
            }
            .sheet(item:$forkPoint) { message in
                VStack(alignment:.leading,spacing:14) {
                    Text("この発言から分岐").font(.headline)
                    Text(message.body).lineLimit(3)
                    HStack {
                        TextField("分岐名",text:$branchTitle)
                        BranchDictation(purpose:.title,draft:$branchTitle)
                    }
                    Picker("目的",selection:$branchPurpose) {
                        ForEach(BranchPurpose.allCases,id:\.self) { purpose in
                            Text(purpose.label).tag(purpose)
                        }
                    }.pickerStyle(.segmented)
                    Text(branchPurpose == .alternative && library.remote == nil
                         ? "読み取り専用で開始します。編集時に別の作業ツリーを作成してください。"
                         : "読み取り専用で開始します。ファイルは複製しません。")
                        .font(.callout).foregroundStyle(.secondary)
                    if branchTitle.count > 500 {Text("分岐名は500文字以内にしてください。").foregroundStyle(.orange)}
                    HStack {
                        Button("キャンセル"){forkPoint=nil}.keyboardShortcut(.cancelAction)
                        Spacer()
                        Button("分岐する"){
                            forkPoint=nil
                            if let node = history.current {perform(.navigate(.fork(node,message.id,branchTitle,branchPurpose)))}
                        }.keyboardShortcut(.return,modifiers:[.control,.command]).disabled(branchTitle.count > 500 || branchTitle.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    }
                }.padding(22).frame(width:380)
                .modifier(BranchRecordingKey(purpose:.title,draft:$branchTitle))
            }
            VStack(alignment:.leading,spacing:10) {
                HStack(spacing:8) {
                    VoiceBar(accent:accent,target:panelTarget,unavailable:(busy && (operating || running == nil)) || reviews.current != nil || history.current == nil,
                             feedback:feedback,locked:$recordingLocked,references:{
                                guard !operating else {return nil}
                                let picking = pickingFiles && filesVisible && visualPage == 0
                                return running == nil ? recentReferences.capture(in:referenceScope,selection:picking ? fileReferences.item:selectedReference,tray:tray,terminal:terminalReference,files:picking ? fileReferences:nil,diagram:visualPage == 2,preview:visualPage == 3):nil
                             },finish:receivePanelSpeech,preview:$voicePreview,enter:{ expected in
                                if let expected {
                                    guard expected == panelTarget,issue.isEmpty else {return false}
                                } else if !composerFocused {return false}
                                guard !busy,!recordingLocked,!wake.paused,
                                      reviews.current == nil,pending == nil,referenceChoice == nil,
                                      reviewingFiles == nil,!workspace.isEmpty else {return false}
                                if operating {
                                    // A queued Return must not submit unseen final text to Jev.
                                    if expected != nil {return true}
                                    submitOperation()
                                } else {prepareQuestion(direct:true)}
                                return true
                             })
                    destinationPicker
                }
                if !operating && !tray.items.isEmpty {
                    ContextSummary(tray:tray,accent:accent){showQuotes.toggle()}
                        .disabled(recordingLocked || busy)
                        .popover(isPresented:$showQuotes) {
                            ContextStrip(tray:tray,accent:accent){perform(.context($0))}
                                .disabled(recordingLocked || busy).padding(12).frame(width:360)
                        }.onDisappear {showQuotes = false}
                }
                TextField(operating ? "Takt に指示… 例：ファイラーを閉じて" : running != nil ? "実行中の "+recipient+" に追加指示…" : recipient == "メモ" ? "メモを書く…" : recipient+" に質問…",text:composerText,selection:$composerSelection,axis:.vertical).focused($composerFocused).font(.system(size:bodySize+1)).lineLimit(compact ? 1...3 : 2...6).textFieldStyle(.plain).allowsHitTesting(!recordingLocked)
                    .onChange(of:voicePreview) { _,partial in
                        if recordingLocked && !partial.isEmpty {followDictation()}
                    }
                if operating {
                    operationControls
                } else if running != nil, let agent = Harness(rawValue:recipient) {
                    StreamPanel(agent:agent,receiving:!partial.isEmpty,recording:recordingLocked){running?.cancel()}
                    if let ledger = activeLedger {
                        InstructionBar(ledger:ledger,agent:agent,destination:(snapshot?.host ?? "")+" / "+root.path+" / "+(history.current?.title ?? ""),
                                       draft:$draft,locked:recordingLocked || reviews.current != nil).id(ledger.id)
                    }
                } else {
                    HStack {
                        Picker("宛先",selection:Binding(get:{recipient},set:chooseRecipient)) {
                            Text("メモ").tag("メモ")
                            ForEach(Harness.allCases,id:\.self){ Text($0.rawValue).tag($0.rawValue) }
                        }.labelsHidden().fixedSize().disabled(busy || recordingLocked || history.current == nil)
                         .help("この会話の宛先を保存します。送信前に内容を確認できます。")
                        Button {
                            if let branch = history.current,let last = history.messages.last {
                                execute(.fork,branch.id+"/"+last.id)
                            }
                        } label:{Image(systemName:"arrow.triangle.branch")}
                            .buttonStyle(.plain).keyboardShortcut("b",modifiers:[.command,.shift])
                            .help("最後の発言から分岐（⇧⌘B）").disabled(history.messages.isEmpty || recordingLocked || busy)
                        DraftMenu(current:composer,saved:history.saved,store:{perform(.storeDraft($0))},recall:{perform(.recallDraft)})
                            .disabled(history.current == nil || busy || recordingLocked)
                        Spacer()
                        Button(recipient == "メモ" ? "保存" : "送信を確認"){prepareQuestion()}.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                            .keyboardShortcut(.return,modifiers:.command)
                            .disabled(recordingLocked || busy || workspace.isEmpty || (draft.isEmpty && quote.isEmpty))
                    }
                }
            }.padding(compact ? 9:13).lens(16)
        }.padding(compact ? 10:14)
    }
    private var operationTree:[OperationRequest.TreeItem] {
        guard snapshot != nil else {return []}
        let scope = referenceScope
        let depth = root.pathComponents.count
        var items = treeRows.map { row in
            OperationRequest.TreeItem(path:row.url.pathComponents.dropFirst(depth).joined(separator:"/"),file:row.isFile,scope:scope)
        }
        if showingDiff && changesOnly {
            let visible = Set(items.filter(\.file).map(\.path))
            for change in changedFiles where !visible.contains(change.path) {
                items.append(.init(path:change.path,file:true,scope:scope))
            }
        }
        return items
    }
    private var treeRows: [TreeRow] {
        func flatten(_ base: URL, _ depth: Int) -> [TreeRow] {
            var rows: [TreeRow] = []
            for item in listing[base.path] ?? [] {
                let file = item.file == true
                let url = base.appendingPathComponent(item.name,isDirectory:!file)
                rows.append(TreeRow(url:url,depth:depth,isFile:file))
                if !file && expanded.contains(url.path) { rows += flatten(url,depth+1) }
            }
            return rows
        }
        return flatten(root,0)
    }

    @ViewState private var pickingFiles = false
    @ViewState private var fileReferences = FileReferences()
    @ViewState private var reviewingFiles:FileQuoteMode?
    private func resetFileReferences() {
        reviewingFiles = nil
        pickingFiles = false
        fileReferences = FileReferences()
    }
    private func pickFile(_ path:String) {
        do {try fileReferences.toggle(path)}
        catch {issue = error.localizedDescription}
    }

    private var fileTree: some View {
        VStack(alignment:.leading, spacing:8) {
            if showingDiff {
                Picker("一覧",selection:$changesOnly) {
                    Text("変更").tag(true)
                    Text("すべて").tag(false)
                }.pickerStyle(.segmented).labelsHidden()
            } else {Text("ファイル").font(.caption.bold()).foregroundStyle(.secondary)}
            HStack(spacing:6) {
                if pickingFiles {
                    Button("終了",systemImage:"xmark"){resetFileReferences()}
                        .labelStyle(.iconOnly).help("選択を終了")
                    Spacer()
                    Button("引用・" + String(fileReferences.paths.count)){reviewingFiles = .paths}
                        .disabled(fileReferences.paths.isEmpty)
                } else {
                    Button("複数選択",systemImage:"checklist"){pickingFiles = true}
                        .buttonStyle(.plain).foregroundStyle(accent)
                }
            }.font(.callout).disabled(busy || snapshot == nil || workspace.isEmpty)
            if showingDiff && changesOnly {
                Button("ステージ…",systemImage:"plus.square"){execute(.stageReview,"")}
                    .buttonStyle(.plain).font(.callout).disabled(busy || recordingLocked || (pickingFiles ? fileReferences.paths.isEmpty:filename.isEmpty))
                Button("コミット…",systemImage:"checkmark.seal"){execute(.commitReview,"")}
                    .buttonStyle(.plain).font(.callout).disabled(busy || recordingLocked)
                ChangeList(files:changedFiles,selected:filename,accent:accent,
                           message:busy ? "取得中…" : snapshot == nil ? "Takt Server 未接続":statusError,picking:pickingFiles ? fileReferences:nil){path in
                    if pickingFiles {pickFile(path);return}
                    perform(.read(root.appendingPathComponent(path)))
                }.disabled(busy || snapshot == nil)
            } else {
            if workspace.isEmpty {
                Button("フォルダを選択"){perform(.choose)}
            } else if treeRows.isEmpty && !busy {
                Text(snapshot == nil ? "Takt Server 未接続" : "表示できる項目なし").foregroundStyle(.secondary)
            }
            FollowingScroll(selection:fileURL?.path) {
                LazyVStack(alignment:.leading,spacing:2) {
                    ForEach(treeRows) { row in
                        let relative = row.url.pathComponents.dropFirst(root.pathComponents.count).joined(separator:"/")
                        let open = expanded.contains(row.id)
                        let chosen = row.isFile && row.id == fileURL?.path
                        Button {
                            if pickingFiles && row.isFile {pickFile(relative);return}
                            perform(row.isFile ? .read(row.url) : .visit(row.url))
                        } label: {
                            HStack(spacing:5) {
                                if pickingFiles && row.isFile {
                                    Image(systemName:fileReferences.contains(relative) ? "checkmark.circle.fill":"circle")
                                        .foregroundStyle(accent)
                                }
                                if !row.isFile {
                                    Image(systemName:open ? "chevron.down" : "chevron.right").font(.caption2).frame(width:9)
                                }
                                Image(systemName:row.isFile ? "doc.text" : (open ? "folder.fill" : "folder"))
                                    .foregroundStyle(row.isFile ? Color.secondary : accent)
                                let name = row.url.lastPathComponent
                                let suffix = row.url.pathExtension
                                ViewThatFits(in:.horizontal) {
                                    Text(verbatim:name).fixedSize()
                                    if row.isFile && !suffix.isEmpty {
                                        VStack(alignment:.leading,spacing:1) {
                                            Text(verbatim:String(name.dropLast(suffix.count+1))).lineLimit(1)
                                            Text(verbatim:"."+suffix).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                    } else {
                                        Text(verbatim:name).lineLimit(2).fixedSize(horizontal:false,vertical:true)
                                    }
                                }.font(.system(size:bodySize)).truncationMode(.middle).accessibilityLabel(Text(verbatim:name))
                            }.padding(.leading,CGFloat(min(5,row.depth)*10))
                                .padding(6).frame(maxWidth:.infinity,alignment:.leading)
                                .background(chosen ? accent.opacity(0.16) : Color.clear,in:RoundedRectangle(cornerRadius:7))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).help(row.url.path).id(row.id)
                    }
                }
            }.disabled(busy || snapshot == nil)
            }
        }.padding(8).background(.primary.opacity(0.04),in:RoundedRectangle(cornerRadius:12))
    }

    @ViewBuilder private func replaceControl(_ item:ContextTray.Item?) -> some View {
        if let source = item?.source {
            let old = tray.outdated(for:source)
            if old.count == 1,let first = old.first {
                Button("引用 "+String(first+1)+" を選択範囲に差し替え") {execute(.replaceCitation,"")}
                    .help("位置と固定状態を維持して差し替え（⌃⇧⌘E）")
                    .disabled(recordingLocked || busy).font(.callout)
            } else if old.count > 1 {
                Button("古い引用が複数あります · 一覧を確認") {execute(.showReferences,"")}
                    .disabled(recordingLocked || busy).font(.callout)
            }
        }
    }

    private var document: some View {
        VStack(alignment:.leading,spacing:10) {
            if let fileURL {
                Text(filename).lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(.secondary).help(fileURL.path)
                if showingDiff { Text(PatchRow.caption(changes)).font(.caption.bold()).foregroundStyle(accent) }
                SourceReader(text:shownText,diff:showingDiff,size:codeSize,accent:accent,selection:$selection,offset:$readerOffset)
                    .id(readerRevision)
                replaceControl(selectedReference)
            } else {
                ContentUnavailableView {
                    Label("ファイルを選択", systemImage:"doc.text.magnifyingglass")
                } description: {
                    Text("Takt Server 経由でコードと差分を読み込みます。")
                } actions: {
                    if workspace.isEmpty { Button("フォルダを開く") { perform(.choose) } }
                    else if !filesVisible { Button("ファイルを表示") { perform(.toggleFiles) } }
                }
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
    }

    private var reader: some View {
        VStack(alignment:.leading,spacing:10) {
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:6) {
                    if visualPage == 0 {
                        Button {perform(.toggleFiles)} label:{
                            Image(systemName:"sidebar.leading").foregroundStyle(filesVisible ? accent : .secondary)
                        }.keyboardShortcut("e",modifiers:[.command,.option]).help("ファイルツリーを切り替え")
                    }
                    HStack(spacing:1) {
                        ForEach(0..<4,id:\.self){ i in
                            let active = visualPage == 0 ? (showingDiff ? i==1:i==0) : visualPage == i
                            let diffLabel = changedFiles.isEmpty ? "Diff":"Diff · " + String(changedFiles.count)
                            Button(["コード",diffLabel,"図解","Preview"][i]){
                                execute([TaktIntent.code,.diff,.diagram,.preview][i],"")
                            }.foregroundStyle(active ? accent : .primary).padding(.horizontal,7).padding(.vertical,7)
                             .background{if active {RoundedRectangle(cornerRadius:9).fill(.primary.opacity(0.10))}}
                        }
                    }.buttonStyle(.plain).padding(4).lens().disabled(busy || recordingLocked)
                    if visualPage == 0 {
                        if showingDiff && !comparison.isEmpty {
                            Button {execute(.expandDiff,"")} label:{Image(systemName:"arrow.up.left.and.arrow.down.right")}
                                .keyboardShortcut("f",modifiers:[.command,.option,.shift])
                                .help("拡大して左右比較").disabled(busy || recordingLocked)
                        }
                    }
                    Button("引用"){execute(.citeSelection,"")}.keyboardShortcut("e",modifiers:[.command,.shift])
                        .disabled(busy || recordingLocked || (visualPage == 0 ? selected.isEmpty : selectedReference == nil))
                }.fixedSize()
            }.fixedSize(horizontal:false,vertical:true)
            if visualPage != 0 {
                if let entry = visuals[visualPage] {
                    VisualHistoryBar(history:visualHistory,current:.init(message:entry.0,artifact:entry.1.id)){chosen in
                        guard !busy,!recordingLocked,let index = visualHistory.index(chosen.id) else {return}
                        openVisual(visualHistory.entries[index].item,message:chosen.id.message)
                    }.disabled(recordingLocked || busy)
                    let scope = referenceScope
                    let follow:(Artifact.Destination)->Void = { link in
                        guard visualPage == 2,visuals[2]?.0 == entry.0,visuals[2]?.1.id == entry.1.id else {return}
                        perform(.source(link,scope))
                    }
                    VisualPanel(item:entry.1,accent:accent,visit:follow,
                                version:VisualVersion(url:notebook.url,message:entry.0,artifact:entry.1.id),cite:{perform(.citeReference($0))},point:{pointer in
                            guard visualPage == 2,visuals[2]?.0 == entry.0,visuals[2]?.1.id == entry.1.id else {return}
                            diagramPointer = pointer
                            if let pointer {recentReferences.remember(pointer.quote,in:referenceScope)}
                        },previewPoint:{pointer in
                            guard scope == referenceScope,visualPage == 3,visuals[3]?.0 == entry.0,visuals[3]?.1.id == entry.1.id else {return}
                            previewPointer = pointer
                            if let pointer,!recordingLocked {recentReferences.remember(pointer.quote,in:scope)}
                        }){ agent,feedback in
                        guard draft.isEmpty && quote.isEmpty else {issue="入力欄の下書きと引用を先に保存してください。";return}
                        chooseRecipient(agent)
                        guard recipient == agent else {return}
                        draft = feedback
                    }.id(entry.0+"/"+entry.1.id).disabled(recordingLocked || busy)
                } else {
                    ContentUnavailableView("会話から開く",systemImage:"macwindow",description:Text("回答にある図解やプレビューのボタンを選択してください。"))
                }
            } else {
            GeometryReader { proxy in
                let compact = proxy.size.width < 360
                HStack(spacing:10) {
                    if filesVisible {
                        fileTree.frame(width:compact ? nil : min(190,proxy.size.width*0.34))
                            .transition(.move(edge:.leading).combined(with:.opacity))
                    }
                    if !compact || !filesVisible { document }
                }.frame(maxWidth:.infinity,maxHeight:.infinity).clipped()
                    .onChange(of:compact,initial:true){ _, new in compactTree = new }
            }
            }
            TerminalPanel(log:executionLog,size:codeSize,accent:accent,active:running != nil,
                          connection:snapshot,folder:library.remote,rex:rex,shellRoot:root,shellSession:library.current?.id ?? "",records:history.terminalHistory,reveal:commandDestination,runID:terminalRunID,selected:{text in
                terminalReference = text.map{ContextTray.Item(text:$0,pinned:false)}
            },pinned:$terminalPin,navigate:{execute($0,"")}){excerpt in
                perform(.citeTerminal(excerpt))
            }.id(history.current?.id)
        }.padding(14)
    }
}
