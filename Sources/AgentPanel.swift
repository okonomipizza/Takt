import SwiftUI

enum VisualSkill {
    static func load(from directory:URL?) -> String? {
        guard let directory,
              let instructions = try? String(contentsOf:directory.appendingPathComponent("SKILL.md"),encoding:.utf8),
              instructions.contains("name: takt-artifact"),
              VisualReply(instructions).items.contains(where:{$0.format == "diagram"}),
              let schema = try? Data(contentsOf:directory.appendingPathComponent("references/schema.json")),
              let object = try? JSONSerialization.jsonObject(with:schema) as? [String:Any],
              object["type"] as? String == "object",object["properties"] != nil,
              let compact = try? JSONSerialization.data(withJSONObject:object,options:[.sortedKeys,.withoutEscapingSlashes]),
              let preview = try? String(contentsOf:directory.appendingPathComponent("references/preview.json"),encoding:.utf8),
              Artifact.decode(preview)?.format == "preview" else {return nil}
        return instructions+"\nThe references below are provided inline. Do not search the workspace for them.\nreferences/schema.json\n" +
            String(decoding:compact,as:UTF8.self)+"\nreferences/preview.json\n"+preview
    }
}

enum ContextChoice:Hashable {case none,previous,merge,fork,recent,preview}

struct Question: Identifiable {
    let id = UUID()
    let agent: Harness
    let root: URL
    let branch: ThreadNode
    let session: String
    let remote:RemoteFolder?
    let text: String
    let context: String
    let visualSkill = VisualSkill.load(from:Bundle.main.resourceURL?.appendingPathComponent("takt-artifact"))
    var sources:[QuoteSource] = []
    var origin:ReferenceScope?
    var composition:ComposerDraft?
    var reviewDraft:ComposerDraft {
        if let composition,composition.message.utf8.elementsEqual(text.utf8) {return composition}
        return ComposerDraft(text:text,tray:ContextTray())
    }
    var previousAnswer:ContextTray.Item?
    var offersPreviousDiagram:Bool {
        guard previousAnswer != nil,sources.isEmpty,let composition,composition.tray.items.isEmpty else {return false}
        return RequestPreset.simpleDiagram(composition.text) || preset == .previousVisual
    }
    var previousMerge:String?
    var mergeLabel = "直前の合流"
    var forkContext:String?
    var preset:RequestPreset = .standard
    var preview:PreviewReference.Attachment?
    var includePreview = false

    mutating func preparePreview(tray:ContextTray,draft:String,messages:[Message]) {
        preview = nil
        includePreview = false
        let references = tray.items.compactMap(\.preview)
        guard references.count == 1,let attachment = references[0].resolve(in:messages) else {return}
        preview = attachment
        let text = OperationRequest.clean(draft)
        let revisions = ["この範囲を直して","この範囲を修正して","この余白を広げて","この余白を狭くして","ここだけ直して","ここだけ修正して","この部分を直して","囲んだ範囲を修正して"]
        includePreview = agent == attachment.agent && tray.items.count == 1 && revisions.contains(text)
    }
    var canEdit:Bool {
        guard branch.parent.isEmpty || (remote == nil && isolated),preset != .unresolvedEdit else {return false}
        if preset == .selectedEdit {
            return sources.count == 1 && sources[0].selectedLines != nil && EditScope(sources).targets.count == 1
        }
        return true
    }
    var isolated = false
    var host = ""
    var previous:HarnessLink?
    var persist = false
    var model:PiModel?

    func attachment(_ include:ContextChoice) -> String? {
        let prefix:String
        switch include {
        case .none:prefix = ""
        case .preview:
            guard let preview else {return nil}
            prefix = "引用した範囲の元のプレビュー（参考資料）\n"+preview.json+"\n\n変更を依頼された場合は、指定範囲以外を保ち、更新後のプレビュー全体を takt-artifact 形式で返してください。\n\n"
        case .recent:prefix = context.isEmpty ? "" : "参考履歴\n"+context+"\n\n"
        case .merge:
            guard let previousMerge else {return nil}
            prefix = mergeLabel+"（親に追加された発言のみ）\n"+previousMerge+"\n\n"
        case .fork:
            guard let forkContext else {return nil}
            prefix = "分岐元のやり取り（参考資料）\n"+forkContext+"\n\n"
        case .previous:
            guard let previousAnswer else {return nil}
            prefix = "直前の回答（参考資料）\n"+previousAnswer.text+"\n\n"
        }
        return prefix
    }

    func prompt(_ include:ContextChoice,visual:Bool,editing:Bool) -> String? {
        guard !editing || canEdit,let prefix = attachment(include) else {return nil}
        var guidance = ""
        if visual {
            guard let visualSkill else {return nil}
            guidance = visualSkill+"\n\n"
            if let composition,RequestPreset.requestsLineDiagram(composition.text) {
                guidance += """
                指定行の処理を format diagram の図解で説明してください。差分では変更前後の挙動を区別してください。
                ファイルと作業ツリーの行番号を確認できたノードには highlight を付けてください。HEAD や Diff 表示の行番号をそのまま移動先に使わないでください。

                """
            }
        }
        if editing && agent.usesQuotedEdit(sources) {
            guidance += "編集対象（変更前の行番号）\n"+EditScope(sources).targets.map(\.label).joined(separator:"\n")+"\n"
            guidance += """
            ファイルを直接変更せず、ツールでの書き込みも行わないでください。行選択がある場合は選択のあるファイルだけが対象です。引用した1ファイルの変更案を回答末尾にJSON配列で添えてください。最大64か所、範囲の重複は禁止。line は変更前の1始まりの行番号、before と after は改行を含まない行の配列。空白も保存してください。コードの範囲引用は選択行だけを置換してください。Diff は変更後の作業ツリーの選択行を使ってください。同じファイルで両方を選択した場合は共通の行が対象です。適用はユーザーの承認後です。
            ```takt-edit
            [{"path":"Sources/Example.swift","line":1,"before":["let n = 1"],"after":["let n = 2"]}]
            ```

            """
        } else if editing { guidance += "依頼範囲のファイル変更は apply_patch で個別に申請し、手動承認を待ってください。コマンドによる書き込みは行わないでください。\n" }
        return guidance+prefix+"質問\n"+text
    }
}

struct EditScopeView:View {
    let scope:EditScope
    var body:some View {
        VStack(alignment:.leading,spacing:5) {
            Label("編集できる範囲 · 1回の提案につき1ファイル",systemImage:"scope")
                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
            if scope.targets.isEmpty {
                Text("編集できる行がありません。変更後の行を含め、抜粋にならない範囲を選んでください。").font(.callout).foregroundStyle(.orange)
            } else {
                ScrollView {
                    VStack(alignment:.leading,spacing:4) {
                        ForEach(scope.targets.indices,id:\.self) { i in
                            Text(verbatim:scope.targets[i].label).font(.callout.monospaced()).textSelection(.enabled)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.frame(height:scope.targets.count == 1 ? 36 : 60)
            }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
            .background(Color.accentColor.opacity(0.09),in:RoundedRectangle(cornerRadius:11))
    }
}

struct OutgoingReview:View {
    enum Page:Hashable {case draft,quotes,history,full}
    let draft:ComposerDraft
    let outgoing:String?
    var attachment:String? = nil
    @LocalState var page:Page = .draft
    var body:some View {
        let count = draft.tray.items.count
        let hasText = !draft.text.isEmpty
        let hasHistory = attachment?.isEmpty == false && outgoing != nil
        let first:Page = hasText ? .draft : count > 0 ? .quotes : .full
        let visible:Page = (page == .history && !hasHistory) || (page == .draft && !hasText) ? first:page
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Picker("送信内容の表示",selection:Binding(get:{visible},set:{page = $0})) {
                    if hasText {Text("依頼文").tag(Page.draft)}
                    if count > 0 {Text("引用 "+String(count)).tag(Page.quotes)}
                    if hasHistory {Text("添付履歴").tag(Page.history)}
                    Text("送信全文").tag(Page.full)
                }.labelsHidden().pickerStyle(.segmented)
                if let outgoing {
                    Text(outgoing.utf8.count.formatted()+" B").font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary).fixedSize().help("送信全文の UTF-8 サイズ")
                }
            }
            ScrollView {
                VStack(alignment:.leading,spacing:8) {
                    switch visible {
                    case .draft:Text(verbatim:draft.text)
                    case .quotes:
                        ForEach(draft.tray.items.indices,id:\.self) {i in
                            let item = draft.tray.items[i]
                            if i > 0 {Divider()}
                            Text(String(i+1)+" · "+(item.pinned ? "固定中":"今回のみ")).font(.caption).foregroundStyle(.secondary)
                            Text(verbatim:item.text).font(.callout.monospaced())
                        }
                    case .history:Text(verbatim:attachment ?? "")
                    case .full:Text(verbatim:outgoing ?? "送信文を作成できません。")
                    }
                }.textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(10)
            }.id(visible).background(.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:12))
        }
        #if APP_RESTART_TEST
        .background(ReviewPageProbe(isDraft:visible == .draft,isHistory:visible == .history,history:hasHistory ? attachment:nil))
        #endif
        .background {
            Button("次の送信内容を表示") {
                switch visible {
                case .draft:page = count > 0 ? .quotes : hasHistory ? .history:.full
                case .quotes:page = hasHistory ? .history:.full
                case .history:page = .full
                case .full:page = first
                }
            }.keyboardShortcut("j",modifiers:[.control,.command]).opacity(0).accessibilityHidden(true)
                .id(hasHistory)
        }
    }
}

struct ChangedSources:View {
    let warnings:[SourceWarning]
    let revisit:(QuoteSource)->Void
    let editing:Bool
    let back:()->Void
    let useSnapshot:()->Void
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Label("引用元を再確認してください",systemImage:"exclamationmark.triangle")
                .font(.headline)
            Text(editing ? "編集依頼は未送信です。ファイルを更新し、変更したい範囲を引用し直してください。" :
                "引用は古い内容のままです。現在の内容を使うには、入力欄に戻って引用し直してください。")
                .fixedSize(horizontal:false,vertical:true)
            if warnings.contains(where:{$0.readable}) {
                Text("開いた後に範囲を選び、古い引用を差し替えられます。").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            Text("変更または読み取り不可 · "+String(warnings.count)+" 件").font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment:.leading,spacing:9) {
                    ForEach(warnings.indices,id:\.self) {index in
                        let warning = warnings[index]
                        HStack {
                            Text(verbatim:warning.label).font(.callout.monospaced()).textSelection(.enabled)
                                .frame(maxWidth:.infinity,alignment:.leading).fixedSize(horizontal:false,vertical:true)
                            if warning.readable {
                                Button("開く"){revisit(warning.source)}
                                    .accessibilityLabel(Text(verbatim:warning.label+"を開く"))
                                    .keyboardShortcut(index == warnings.firstIndex(where:{$0.readable}) ? KeyboardShortcut("o",modifiers:[.control,.command]):nil)
                            }
                        }
                    }
                }.padding(10)
            }.frame(height:135).background(.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:10))
            HStack {
                Button("入力欄に戻る",action:back).keyboardShortcut(.cancelAction)
                Spacer()
                if !editing {
                    Button("引用時の内容で送信",action:useSnapshot)
                        .keyboardShortcut(.return,modifiers:[.control,.option,.command])
                        .help("古い引用を送信（⌃⌥⌘Return）")
                }
            }
        }.padding(20).frame(width:420)
    }
}

struct PiHistoryRoute:Equatable {
    let previous,selected:PiModel?
    init?(resuming:Bool,previous:PiModel?,selected:PiModel?) {
        guard resuming,previous == nil || previous != selected else {return nil}
        self.previous = previous
        self.selected = selected
    }
}

struct PiHistoryNotice:View {
    let route:PiHistoryRoute
    @Binding var approved:PiHistoryRoute?
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            Label("履歴を渡す送信先を確認",systemImage:"exclamationmark.triangle").foregroundStyle(.orange)
            Text(verbatim:"前回の指定　"+(route.previous?.title ?? "不明（Pi の会話設定）"))
            Text(verbatim:"今回の指定　"+(route.selected?.title ?? "Pi の既定・会話設定（送信先未指定）"))
            Text("別のサービスが過去の会話を参照する可能性があります。履歴を渡さない場合は再開をオフにしてください。")
            Toggle("この指定で過去の会話を引き継ぐ",isOn:Binding(
                get:{approved == route},set:{approved = $0 ? route:nil}))
                .toggleStyle(.checkbox)
                .keyboardShortcut("h",modifiers:[.control,.option,.command])
                .help("履歴の引き継ぎ確認を切り替える（⌃⌥⌘H）")
        }.font(.callout).fixedSize(horizontal:false,vertical:true)
    }
}

struct ConfirmQuestion:View {
    let question: Question
    let scope:EditScope
    let rex:Rex
    let send:(ContextChoice,Bool,Bool,Bool,PiModel?)->Void
    let revisit:(QuoteSource)->Void
    init(question:Question,rex:Rex,revisit:@escaping (QuoteSource)->Void = {_ in},send:@escaping (ContextChoice,Bool,Bool,Bool,PiModel?)->Void) {
        self.question = question
        self.revisit = revisit
        scope = EditScope(question.sources)
        self.rex = rex
        self.send = send
        _pi = LocalState(initialValue:PiPickerState(question.model))
        _editing = LocalState(initialValue:question.preset == .selectedEdit && question.canEdit &&
                              question.sources.count == 1 && question.sources.first?.selectedLines?.isEmpty == false)
        _visual = LocalState(initialValue:question.includePreview || [.visual,.previousVisual,.forkVisual,.mergeVisual].contains(question.preset))
        let initial:ContextChoice
        if question.includePreview {initial = .preview}
        else if [.mergePlan,.mergeVisual].contains(question.preset),question.previousMerge != nil {initial = .merge}
        else if question.preset == .forkVisual,question.forkContext != nil {initial = .fork}
        else if question.preset == .previousVisual,question.previousAnswer != nil {initial = .previous}
        else {initial = .none}
        _include = LocalState(initialValue:initial)
    }
    @LocalState private var pi:PiPickerState
    @Environment(\.dismiss) private var dismiss
    @LocalState private var persist = false
    @LocalState private var approvedRoute:PiHistoryRoute?
    private var historyRoute:PiHistoryRoute? {
        PiHistoryRoute(resuming:persist && question.agent == .pi && question.previous != nil,
                       previous:question.model,selected:pi.selectedModel)
    }
    private var destinationReady:Bool {
        pi.ready && (historyRoute == nil || historyRoute == approvedRoute)
    }
    @LocalState private var include:ContextChoice
    @LocalState private var editing:Bool
    @LocalState private var visual:Bool
    @LocalState private var checking = false
    @LocalState private var sourceWarnings:[SourceWarning] = []
    @LocalState private var confirmSnapshot = false
    @LocalState private var checkFailure = ""

    @LocalState private var sent = false
    private func commit() {
        guard !sent,destinationReady else {return}
        sent = true
        dismiss()
        send(include,visual,editing,persist,pi.selectedModel)
    }

    private func verify() async {
        guard checking else {return}
        defer {checking = false}
        do {
            let warnings = try await rex.sourceWarnings(question.sources,root:question.root,remote:question.remote,
                                                      session:question.session,host:question.host)
            try Task.checkCancellation()
            if warnings.isEmpty {commit();return}
            sourceWarnings = warnings
            confirmSnapshot = true
        } catch is CancellationError {} catch {checkFailure = error.localizedDescription}
    }
    static func height(for available:CGFloat) -> CGFloat {
        min(620,max(380,available - 120))
    }
    private var panelHeight:CGFloat {
        Self.height(for:NSApp.keyWindow?.screen?.visibleFrame.height ?? NSScreen.main?.visibleFrame.height ?? 740)
    }

    private var options:some View {
        VStack(alignment:.leading,spacing:14) {
            Text((question.remote.map{"Remote · "+$0.label} ?? "この Mac")+"  /  "+question.root.path+"  /  "+question.branch.title)
                .font(.callout).textSelection(.enabled)
            if let remote = question.remote {
                Text("Rex 経由で "+remote.label+" の CLI に送ります。通信中は接続先の /tmp に質問と回答の一時ファイルを作ります。").font(.callout)
            }
            if question.agent == .pi {
                PiModelPicker(state:$pi,inspect:{model in
                    try await rex.inspectPiModel(root:question.root,session:question.session,remote:question.remote,model:model)
                }) {
                    try await rex.piModels(root:question.root,session:question.session,remote:question.remote)
                }
            }
            if question.preset == .unresolvedEdit && !question.includePreview {
                Label("読み取り専用です。編集可能な会話でコードか Diff の変更後の行を1件だけ引用し、「ここだけ修正」または「変更後の6行目だけ修正して」のように、範囲を一度だけ指定してください。",systemImage:"lock")
                    .font(.callout).fixedSize(horizontal:false,vertical:true)
            }
            if question.agent == .pi && question.canEdit {
                Toggle("引用したコードの変更案を確認して適用",isOn:$editing)
                    .disabled(scope.targets.isEmpty)
                if editing && question.remote != nil {
                    Text("許可すると、変更後のファイルを Rex 経由で転送し、元の内容を再照合して置き換えます。").font(.callout)
                }
                Text("コードと Diff の範囲引用は選択行のみ、両方ある場合は共通の行が対象です。Pi のツールは無効です。").font(.caption)
            }
            if question.agent == .codex && question.canEdit {
                if question.agent.usesQuotedEdit(question.sources) {
                    Toggle("選択行の変更案を確認して適用",isOn:$editing)
                        .disabled(scope.targets.isEmpty)
                    Text("Codex は読み取り専用で動作します。Takt が承認後に1ファイルの選択行だけを置換します。コードと Diff の両方を選んだ場合は共通の行が対象です。").font(.caption)
                } else {
                    Toggle("ファイル変更の個別承認を受け付ける",isOn:$editing)
                }
            }
            if question.agent.usesQuotedEdit(question.sources) && (editing || (scope.targets.isEmpty && !question.sources.isEmpty)) &&
               question.canEdit {
                EditScopeView(scope:scope)
            }
            Text(editing ? "変更内容を確認するたびに、その変更だけを許可できます。コマンドの権限拡大は許可しません。" : question.agent == .codex ? "読み取り専用で起動します。Codex はファイルを参照できます。" :
                 "Pi の組み込みツールと拡張の自動読み込みをオフにします。")
            Text("設定済みのモデルに質問やプロジェクトの情報が送られる場合があります。利用料が発生することがあります。")
                .font(.callout).foregroundStyle(.secondary)
            Toggle("図解・Preview 用の Takt Skill を添付",isOn:$visual)
            if visual,let skill = question.visualSkill {
                Text("添付済み · 手順・形式定義・Preview の例（"+skill.utf8.count.formatted()+" バイト）").font(.caption).foregroundStyle(.secondary)
            }
            Toggle(question.previous == nil ? "接続先に新しい "+question.agent.rawValue+" 会話を保存" : "この枝の "+question.agent.rawValue+" 会話を再開",isOn:$persist)
                .keyboardShortcut("r",modifiers:[.control,.option,.command])
                .help("会話の保存・再開を切り替える（⌃⌥⌘R）")
            if persist {
                Text("接続先に履歴が残ります。再開時は下の送信文に加え、過去の会話もモデルが参照します。").font(.callout)
            }
            if let historyRoute {
                PiHistoryNotice(route:historyRoute,approved:$approvedRoute)
            }
            if !question.context.isEmpty || question.preview != nil || question.previousMerge != nil || question.forkContext != nil || question.previousAnswer != nil {
                VStack(alignment:.leading,spacing:5) {
                    Picker("添付履歴",selection:$include) {
                        Text("なし").tag(ContextChoice.none)
                        if question.previousAnswer != nil {Text("直前の回答").tag(ContextChoice.previous)}
                        if question.previousMerge != nil {Text(question.mergeLabel).tag(ContextChoice.merge)}
                        if question.forkContext != nil {Text("分岐元").tag(ContextChoice.fork)}
                        if question.preview != nil {Text("元の画面").tag(ContextChoice.preview)}
                        if !question.context.isEmpty {Text("直近の履歴").tag(ContextChoice.recent)}
                    }.pickerStyle(.menu)
                    if let preview = question.preview {
                        Text(verbatim:"元の画面 · "+preview.title+" · "+preview.agent.rawValue+" 作成").font(.callout)
                        if include != .preview {
                            Text("元の画面は未添付です。必要なら添付履歴で選べます。").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if include == .previous,let item = question.previousAnswer {
                        Text(verbatim:String(item.text.split(separator:"\n").dropFirst().joined(separator:" ").prefix(120)))
                            .font(.callout).lineLimit(2).textSelection(.enabled)
                        Text("直前の回答本文のみ · 先頭4,000文字まで").font(.caption).foregroundStyle(.secondary)
                    } else if include == .merge,let merged = question.previousMerge {
                        Text(verbatim:String(merged.prefix(160))).font(.callout).lineLimit(3).textSelection(.enabled)
                        Text("親に追加した発言のみ · "+merged.count.formatted()+"文字").font(.caption).foregroundStyle(.secondary)
                        if question.preset == .mergePlan && !editing {
                            Text("現在は読み取り専用です。変更を依頼するには、上の編集設定を確認してください。").font(.caption).foregroundStyle(.orange)
                        }
                    } else if include == .fork,let source = question.forkContext {
                        Text(verbatim:String(source.prefix(160))).font(.callout).lineLimit(3).textSelection(.enabled)
                        Text("分岐点までの1往復以内 · "+source.count.formatted()+"文字").font(.caption).foregroundStyle(.secondary)
                    } else if include == .recent {
                        Text("この枝の質問・追加指示・回答・合流内容を最大12件含めます。").font(.caption)
                    } else if visual && question.preset == .visual && question.sources.isEmpty && !(persist && question.previous != nil) {
                        Text("前の回答を図にする場合は、添付履歴を選んでください。").font(.caption).foregroundStyle(.orange)
                    }
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            let outgoing = question.prompt(include,visual:visual,editing:editing)
            HStack {
                Text(question.agent.rawValue+" に質問").font(.title2.bold())
                Spacer()
                if question.offersPreviousDiagram && (include == .previous || (visual && include == .none)) {
                    Button {
                        include = include == .previous ? .none : .previous
                    } label: {
                        Label(include == .previous ? "直前の回答を外す" : "直前の回答を添付",
                              systemImage:include == .previous ? "checkmark.circle.fill" : "paperclip")
                    }.keyboardShortcut("p",modifiers:[.control,.command])
                     .help("直前の回答本文だけを添付または解除（⌃⌘P）")
                }
            }
            ScrollView {
                options.padding(.trailing,8)
            }.scrollBounceBehavior(.basedOnSize)
            Divider()
            OutgoingReview(draft:question.reviewDraft,outgoing:outgoing,attachment:question.attachment(include))
                .frame(height:max(105,panelHeight * 0.25))
                #if APP_RESTART_TEST
                .background(OutgoingProbe(text:outgoing))
                #endif
            if outgoing == nil {
                Text("図解用の Takt Skill を読み込めません。添付をオフにするか、アプリを再インストールしてください。").foregroundStyle(.orange)
            } else if let outgoing,outgoing.utf8.count > 120_000 {
                Text("送信文が120 KBを超えています。引用や履歴を減らしてください。").foregroundStyle(.orange)
            }
            if !checkFailure.isEmpty {Text(checkFailure).foregroundStyle(.red).font(.callout)}
            HStack {
                Button("キャンセル"){dismiss()}.keyboardShortcut(.cancelAction)
                Spacer()
                if include == .preview {
                    Text("選択範囲外も含むプレビュー全体を添付").font(.callout).foregroundStyle(.orange)
                        .fixedSize(horizontal:false,vertical:true)
                    Spacer()
                }
                Button("送信"){
                    guard !sent,!checking,!confirmSnapshot,destinationReady else {return}
                    if question.sources.isEmpty {commit()} else {checkFailure="";checking=true}
                }.buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return,modifiers:[.control,.command]).help("確認した内容を送信（⌃⌘Return）")
                    .disabled(sent || confirmSnapshot || !destinationReady || (outgoing?.utf8.count ?? Int.max) > 120_000)
            }
        }.padding(22).frame(width:490,height:panelHeight).disabled(checking)
        .overlay {
            if checking {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("引用元を確認中…")
                    Button("中止"){checking=false}
                }.padding().background(.regularMaterial,in:RoundedRectangle(cornerRadius:14))
            }
        }
        .onChange(of:historyRoute){_,_ in approvedRoute = nil}
        .task(id:checking){await verify()}
        .sheet(isPresented:$confirmSnapshot) {
            ChangedSources(warnings:sourceWarnings,revisit:{source in
                confirmSnapshot = false
                revisit(source)
                dismiss()
            },editing:editing,back:{
                confirmSnapshot = false
                dismiss()
            },useSnapshot:{
                guard !editing,!sourceWarnings.isEmpty else {return}
                confirmSnapshot = false
                commit()
            }).interactiveDismissDisabled()
        }
    }
}

struct StreamPanel:View {
    let agent:Harness
    let receiving:Bool
    var recording = false
    let stop:()->Void
    var body:some View {
        HStack {
            ProgressView().controlSize(.small)
            Text(agent.rawValue+(receiving ? " · 回答中" : " · 応答待ち")).font(.callout)
            Spacer()
            Button("中断",action:stop).keyboardShortcut(.cancelAction).disabled(recording)
        }
    }
}

struct RunDetails:View {
    let run:RunRecord
    let live:Bool
    var closeInterrupted:(()->Void)? = nil
    @LocalState private var confirmingClose = false
    var body:some View {
        DisclosureGroup {
            VStack(alignment:.leading,spacing:6) {
                Text(run.started+" UTC").monospacedDigit()
                Text("実行 ID  "+run.id).textSelection(.enabled)
                Text(run.editing ? "個別承認あり":"編集なし")
                if let model = run.requestedModel {
                    Text(verbatim:"指定モデル · "+model.title).textSelection(.enabled)
                }
                Text(run.usage?.label ?? "トークン数を取得できません").foregroundStyle(.secondary)
                if !run.commands.isEmpty {
                    Label("Terminal · 直近のコマンド（最大20件）",systemImage:"terminal").bold()
                    ForEach(run.commands.indices,id:\.self){index in
                        let command = run.commands[index]
                        Text(verbatim:String(index+1)+"  "+command.label)
                            .font(.system(.caption,design:.monospaced))
                            .foregroundStyle(command.status == .failed ? Color.red : Color.primary)
                            .textSelection(.enabled)
                    }
                }
                ForEach(run.instructions.indices,id:\.self){i in
                    Text(verbatim:"追加指示 · "+run.instructions[i]).textSelection(.enabled)
                }
                ForEach(run.decisions.indices,id:\.self){i in
                    Text(verbatim:run.decisions[i]).textSelection(.enabled)
                }
                if !run.decisions.isEmpty {
                    Text("許可は変更の適用を保証しません。Diff で確認してください。")
                }
                if !live && run.outcome != "completed" {
                    Text("質問は自動再送されません。未完了の実行は Takt Server で照合できます。")
                    if run.outcome == "pending",let closeInterrupted {
                        Button("結果不明のまま記録を閉じる…"){confirmingClose = true}
                            .alert("この実行の記録を閉じますか？",isPresented:$confirmingClose) {
                                Button("キャンセル",role:.cancel){}
                                Button("記録を閉じる"){closeInterrupted()}
                            } message:{
                                Text(verbatim:run.agent+" · "+run.started+" UTC\nTakt Server 側の処理は停止しません。別の Takt で実行中の場合は閉じないでください。下書きと履歴は残ります。ゴミ箱に移すと通常の自動削除設定が適用されます。")
                            }
                    }
                    if !run.draft.isEmpty {
                        Text("未確定の回答").bold()
                        Text(verbatim:run.draft).textSelection(.enabled)
                    }
                }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(8)
        } label:{
            VStack(alignment:.leading,spacing:4) {
                Text(run.agent+" · "+(live ? "実行中":run.label))
                    .foregroundStyle(live || run.outcome == "completed" ? Color.secondary:.orange)
                if !live,run.needsCommandReview {
                    Label("Terminal · "+run.commandSummary,systemImage:"terminal")
                        .foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
                }
                if run.recheckFailed {
                    Label("対象の一致を確認できず、変更を見送りました。最新の Diff を確認してください。",systemImage:"exclamationmark.triangle")
                        .foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
                }
            }
        }.font(.caption)
    }
}

struct DraftMenu:View {
    let current:ComposerDraft
    let saved:ComposerDraft?
    let store:(Bool)->Void
    let recall:()->Void
    @LocalState private var confirming = false
    private var matches:Bool {saved == current}
    var body:some View {
        Menu {
            Button(saved == nil ? "下書きをこの Mac に保存":"保存した下書きを更新"){store(false)}
                .disabled(matches || current.message.isEmpty)
            if saved != nil {
                Button("保存した下書きに戻す"){
                    if current.message.isEmpty {recall()} else {confirming = true}
                }.disabled(matches)
                Button("保存分を削除して入力欄は残す",role:.destructive){store(true)}
            }
            Divider()
            Text("引用と文字起こしを含みます。バックアップにも保存されます。")
        } label: {
            Image(systemName:matches ? "bookmark.fill" : saved == nil ? "bookmark":"bookmark.circle")
                .accessibilityLabel("下書き")
        }.menuStyle(.borderlessButton).fixedSize().help(matches ? "保存済みの下書き":"下書きの保存と復元")
        .alert("入力欄を保存した内容に戻しますか？",isPresented:$confirming) {
            Button("キャンセル",role:.cancel){}
            Button("戻す",role:.destructive){recall()}
        } message:{Text("今の文章と引用は置き換わります。")}
    }
}

struct ContextSummary:View {
    let tray:ContextTray
    let accent:Color
    let open:()->Void
    var body:some View {
        let pins = tray.items.filter(\.pinned).count
        let title = tray.items.last?.text.prefix(while: {!$0.isNewline}) ?? ""
        Button(action:open) {
            HStack(spacing:7) {
                Label("引用 \(tray.items.count)",systemImage:"text.quote").fixedSize()
                if pins > 0 {
                    Label(String(pins),systemImage:"pin.fill").fixedSize().foregroundStyle(accent)
                        .accessibilityLabel("固定 \(pins)件")
                }
                Text(verbatim:String(title)).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
                Image(systemName:"chevron.up").foregroundStyle(.secondary)
            }.font(.caption).padding(.horizontal,9).padding(.vertical,6)
             .background(accent.opacity(0.09),in:RoundedRectangle(cornerRadius:9))
             .contentShape(Rectangle())
        }.buttonStyle(.plain).help("引用一覧を開く · ⌃⌥⌘E")
    }
}

struct ContextStrip:View {
    let tray:ContextTray
    let accent:Color
    let apply:(ContextTray.Action)->Void
    @LocalState var showingDetail = false
    @LocalState var chosen:String?
    private var index:Int? {tray.selectedIndex(chosen)}
    private func step(_ offset:Int) {
        guard let index,tray.items.indices.contains(index+offset) else {return}
        chosen = tray.items[index+offset].text
    }
    private func pinButton(_ row:Int) -> some View {
        let pinned = tray.items[row].pinned
        return Button(pinned ? "固定解除 ⌥P":"固定 ⌥P") {
            guard let index else {return}
            chosen = tray.items[index].text
            apply(.pin(index))
        }.keyboardShortcut("p",modifiers:.option)
         .help(pinned ? "回答完了またはメモ保存後に入力欄から外す":"この会話の次の質問にも残す")
    }
    private func navigation(_ index:Int) -> some View {
        HStack(spacing:10) {
            Button("⌥↑"){step(-1)}.keyboardShortcut(.upArrow,modifiers:.option)
                .disabled(index == 0).accessibilityLabel("前の引用")
            Text("\(index+1)/\(tray.items.count)").monospacedDigit().foregroundStyle(.secondary)
            Button("⌥↓"){step(1)}.keyboardShortcut(.downArrow,modifiers:.option)
                .disabled(index+1 == tray.items.count).accessibilityLabel("次の引用")
        }
    }
    // Keep the native popover anchored as the user moves between list and detail.
    private var panelHeight:CGFloat {CGFloat(65 + 34 * min(5,max(3,tray.items.count)))}
    var body:some View {
        VStack(spacing:0) {
            if showingDetail,let index {
                VStack(alignment:.leading,spacing:10) {
                    HStack {
                        Button {showingDetail = false} label:{
                            Label("一覧に戻る",systemImage:"chevron.left")
                        }.keyboardShortcut(.cancelAction)
                        Spacer()
                        navigation(index)
                    }.foregroundStyle(accent).font(.callout)
                    Divider()
                    ScrollView {
                        Text(verbatim:tray.items[index].text).textSelection(.enabled).font(.body.monospaced())
                            .frame(maxWidth:.infinity,alignment:.leading)
                    }.id(tray.items[index].text).frame(maxHeight:.infinity)
                    Divider()
                    HStack {
                        let pinned = tray.items[index].pinned
                        Label(pinned ? "固定中":"今回のみ",systemImage:pinned ? "pin.fill":"pin.slash")
                            .foregroundStyle(pinned ? accent:Color.secondary)
                        Spacer()
                        pinButton(index).foregroundStyle(accent)
                    }.font(.callout)
                }
            } else {
                list
            }
        }.frame(height:panelHeight).buttonStyle(.plain)
        #if APP_RESTART_TEST
        .background(ReferenceProbe(detail:showingDetail,selection:index))
        #endif
    }
    private var list:some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Text("引用 · "+String(tray.items.count)).font(.caption.bold()).foregroundStyle(.secondary)
                Spacer()
                if tray.items.count > 1 && tray.items.contains(where:{!$0.pinned}) {
                    Button("固定以外を外す"){apply(.clearTemporary)}.font(.caption)
                }
            }
            FollowingScroll(selection:index.map{String($0)}) {
                VStack(spacing:5) {
                    ForEach(tray.items.indices,id:\.self) {i in
                        let item = tray.items[i]
                        HStack(spacing:8) {
                            Button {chosen = item.text;apply(.pin(i))} label:{
                                Image(systemName:item.pinned ? "pin.fill":"pin")
                                    .foregroundStyle(item.pinned ? accent:Color.secondary)
                            }.help(item.pinned ? "固定を解除":"この枝で次の質問にも残す")
                            Button {chosen = item.text;showingDetail = true} label:{
                                Text(verbatim:item.text.components(separatedBy:"\n").first ?? "")
                                    .lineLimit(1).truncationMode(.middle).font(.caption.monospaced())
                                    .frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                            }.help("引用の全文を表示")
                            Button {apply(.remove(i))} label:{Image(systemName:"xmark")}.help("引用を外す")
                        }.padding(.horizontal,9).frame(height:29)
                         .background(accent.opacity(item.pinned ? 0.16:0.075),in:RoundedRectangle(cornerRadius:9))
                         .overlay {RoundedRectangle(cornerRadius:9).stroke(i == index ? accent:.clear,lineWidth:1.5).padding(1).allowsHitTesting(false)}
                         .id(String(i))
                    }
                }
            }.frame(maxHeight:.infinity)
            if let index {
                HStack(spacing:10) {
                    navigation(index)
                    Spacer(minLength:2)
                    pinButton(index)
                    Button("全文 ↩"){showingDetail = true}.keyboardShortcut(.defaultAction)
                }.font(.callout).foregroundStyle(accent).padding(.top,4)
            }
        }
    }
}

struct InstructionBar:View {
    let ledger:RunLedger
    let agent:Harness
    let destination:String
    @Binding var draft:String
    let locked:Bool
    @LocalState private var preview:String?
    @LocalState private var issue = ""

    var body:some View {
        VStack(alignment:.leading,spacing:5) {
            TimelineView(.periodic(from:.now,by:0.35)) { _ in
                if let item = ledger.instruction {
                    HStack {
                        Text(item.state == .waiting ? "追加指示 · 送信待ち" :
                             item.state == .dispatching ? "追加指示 · 受付確認中" : "追加指示 · "+item.state.receipt)
                        Spacer()
                        if item.state == .waiting {
                            Button("取り消す") {
                                do {
                                    try ledger.transition(item,to:.cancelled)
                                    if draft.isEmpty {draft = item.body}
                                } catch {issue = error.localizedDescription}
                            }
                        } else if item.state.finished {
                            Button("閉じる"){ledger.release(item)}
                        }
                    }
                    Text(verbatim:item.body).lineLimit(2).textSelection(.enabled)
                } else if let preview {
                    Text(agent.rawValue+" · "+destination).lineLimit(2).truncationMode(.middle)
                    ScrollView {Text(verbatim:preview).textSelection(.enabled)}.frame(maxHeight:70)
                    HStack {
                        Button("戻る"){self.preview = nil}
                        Spacer()
                        Button("追加指示を送信") {
                            guard draft == preview else {return}
                            do {
                                try ledger.enqueue(preview,agent:agent)
                                draft = ""; self.preview = nil; issue = ""
                            } catch {issue = error.localizedDescription}
                        }.disabled(draft != preview).buttonStyle(.borderedProminent)
                            .keyboardShortcut(.return,modifiers:[.control,.command]).help("確認した追加指示を送信（⌃⌘Return）")
                    }
                } else {
                    Button("追加指示を確認",systemImage:"text.bubble") {preview = draft;issue = ""}
                        .keyboardShortcut(.return,modifiers:[.command,.shift])
                        .disabled(draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }
            if !issue.isEmpty {Text(issue).foregroundStyle(.red)}
        }.font(.callout).disabled(locked)
    }
}

struct InstructionMessage:View {
    let text:String
    let accent:Color
    let size:Double
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            Label("追加指示",systemImage:"text.bubble").font(.caption.weight(.medium)).foregroundStyle(accent)
            Text(verbatim:text).font(.system(size:size+1)).textSelection(.enabled)
        }.padding(.horizontal,14).padding(.vertical,10)
         .background(accent.opacity(0.12),in:UnevenRoundedRectangle(topLeadingRadius:17,bottomLeadingRadius:17,bottomTrailingRadius:5,topTrailingRadius:17))
         .frame(maxWidth:.infinity,alignment:.trailing)
    }
}

struct PiPickerState {
    let previous:PiModel?
    private(set) var catalog:[PiModel]?
    var models:[PiModel] {catalog ?? []}
    func neighbor(_ step:Int)->PiModel? {
        guard !manual,!checking,!loading,!models.isEmpty else {return nil}
        guard let model,let index = models.firstIndex(of:model) else {
            return step < 0 ? models.last:models.first
        }
        let next = index + step
        return models.indices.contains(next) ? models[next]:nil
    }
    var unlisted:PiModel? {
        guard let model,!models.contains(model) else {return nil}
        return model
    }
    mutating func replaceCatalog(_ list:[PiModel]?) {
        catalog = list
        notice = ""
        clearInspection()
    }
    var model:PiModel?
    var manual = false
    var provider,identifier:String
    var checking = false
    var checkResult = ""
    private(set) var inspected:PiModel?
    mutating func clearInspection() {
        inspected = nil
        checkResult = ""
    }
    mutating func record(_ result:PiInspection) {
        checkResult = result.summary
        inspected = result.listed && !manual && model == nil ? result.model:nil
    }
    mutating func chooseInspected() {
        guard ready,!manual,model == nil,let inspected else {return}
        if let catalog,!catalog.contains(inspected) {self.catalog = nil}
        model = inspected
        notice = ""
        clearInspection()
    }
    var loading = false
    var notice = ""
    init(_ previous:PiModel?) {
        self.previous = previous
        model = previous
        provider = previous?.provider ?? ""
        identifier = previous?.id ?? ""
    }
    var selectedModel:PiModel? {
        manual ? PiModel(["provider":provider,"id":identifier]) : model
    }
    var ready:Bool {!checking && !loading && (!manual || selectedModel != nil)}
}

struct PiModelPicker:View {
    @Binding var state:PiPickerState
    let inspect:(PiModel?) async throws -> PiInspection
    let fetch:() async throws -> [PiModel]
    var body:some View {
        HStack {
            if state.manual {
                TextField("プロバイダー ID",text:$state.provider)
                TextField("モデル ID",text:$state.identifier)
            } else {
                Picker("モデル",selection:$state.model) {
                    Text("Pi の既定・会話設定").tag(nil as PiModel?)
                    if let missing = state.unlisted {
                        Text(verbatim:(state.catalog == nil ? "指定中 · ":"一覧外 · ")+missing.title).tag(Optional(missing))
                    }
                    ForEach(state.models,id: \.self){item in Text(verbatim:item.title).tag(Optional(item))}
                }.disabled(state.loading || (state.models.isEmpty && state.model == nil))
                Button(state.loading ? "取得中…" : state.catalog == nil ? "一覧を取得":"再取得"){
                    state.replaceCatalog(nil)
                    state.loading = true
                }.keyboardShortcut("m",modifiers:[.control,.command]).disabled(state.loading)
                 .help("Pi のモデル一覧を取得（⌃⌘M）")
            }
            Button(state.manual ? "一覧から選択":"直接指定"){state.manual.toggle()}.disabled(state.loading)
        }.disabled(state.checking).task(id:state.loading) {
            guard state.loading else {return}
            defer {state.loading = false}
            do {
                let list = try await fetch()
                try Task.checkCancellation()
                state.replaceCatalog(list)
            } catch {
                if !Task.isCancelled {state.notice = error.localizedDescription}
            }
        }
        HStack {
            if !state.manual,!state.models.isEmpty {
                Button {state.model = state.neighbor(-1)} label:{Image(systemName:"chevron.left")}
                    .keyboardShortcut("[",modifiers:[.control,.option,.command])
                    .disabled(state.neighbor(-1) == nil).help("前のモデル（⌃⌥⌘[）")
                Button {state.model = state.neighbor(1)} label:{Image(systemName:"chevron.right")}
                    .keyboardShortcut("]",modifiers:[.control,.option,.command])
                    .disabled(state.neighbor(1) == nil).help("次のモデル（⌃⌥⌘]）")
            }
            Button(state.checking ? "照合中…" : "起動モデルを確認") {
                state.clearInspection()
                state.checking = true
            }.keyboardShortcut("i",modifiers:[.control,.command]).disabled(!state.ready)
            Text("⌃⌘I · 新規会話の設定で確認します。質問は送りません。").font(.caption).foregroundStyle(.secondary)
        }.task(id:state.checking) {
            guard state.checking else {return}
            defer {state.checking = false}
            let selected = state.selectedModel
            do {
                let actual = try await inspect(selected)
                try Task.checkCancellation()
                guard selected == state.selectedModel else {return}
                state.record(actual)
            } catch {
                if !Task.isCancelled {
                    state.checkResult = "質問は未送信です。"+error.localizedDescription
                }
            }
        }.onChange(of:state.selectedModel){_,_ in state.clearInspection();state.notice = ""}
         .onChange(of:state.manual){_,_ in state.clearInspection()}
        if !state.checkResult.isEmpty {
            Text(verbatim:state.checkResult).font(.callout).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
        }
        if state.inspected != nil {
            Button("このモデルを送信先に指定　⌃⌘U"){state.chooseInspected()}
                .keyboardShortcut("u",modifiers:[.control,.command])
                .disabled(!state.ready)
        }
        if let model = state.selectedModel {
            Text("質問を渡す前に Pi の実行モデルと照合します。").font(.caption).foregroundStyle(.secondary)
            Text(verbatim:(model == state.previous ? "前回の指定 · " : "送信先 · ")+model.title)
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
        }
        if state.manual {
            Text("接続先の Pi に設定済みの ID のみ入力してください。API キーは入力しないでください。").font(.callout)
        } else if let list = state.catalog {
            Text(verbatim:Rex.providerCounts(list)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            if list.isEmpty {
                Text(verbatim:Rex.catalogSummary(list)+" 設定後に「再取得」を押してください。")
                    .font(.callout).fixedSize(horizontal:false,vertical:true)
            }
            if state.unlisted != nil {
                Text("現在の指定は一覧外です。送信前に「起動モデルを確認」で照合できます。")
                    .font(.callout).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
            }
        } else if !state.notice.isEmpty {Text(state.notice).font(.callout).foregroundStyle(.secondary)}
    }
}

#if APP_RESTART_TEST
extension ConfirmQuestion {
    @MainActor static func verifyHistoryKeys() async throws {
        let old = PiModel(["provider":"ollama-cloud","id":"same"])!
        let direct = PiModel(["provider":"deepseek","id":"same"])!
        var q = Question(agent:.pi,root:RestartFixture.root,
            branch:ThreadNode(id:"test",title:"再開",parent:"",head:"",fork:""),
            session:"test",remote:nil,text:"続けて",context:"")
        q.previous = HarnessLink(host:"test",cwd:q.root.path,thread:"test",turn:"test")
        q.model = old
        var sends = 0
        var panel = ConfirmQuestion(question:q,rex:Rex()) {_,_,_,persist,model in
            guard persist,model == direct else {RestartFixture.fail("unexpected Pi destination")}
            sends += 1
        }
        var picker = PiPickerState(old)
        picker.replaceCatalog([old,direct])
        panel._pi = LocalState(initialValue:picker)
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:490,height:620),styleMask:[.titled],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        window.title = "Takt · Pi 再開確認テスト"
        window.contentView = NSHostingView(rootView:panel)
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer {window.close()}
        try await Task.sleep(for:.milliseconds(400))
        func press(_ char:String,_ code:UInt16) async throws {
            let send = code == 36
            guard let event = NSEvent.keyEvent(with:.keyDown,location:.zero,
                modifierFlags:send ? [.control,.command]:[.control,.option,.command],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
                context:nil,characters:char,charactersIgnoringModifiers:char,isARepeat:false,keyCode:code)
                else {RestartFixture.fail("Pi key")}
            if !window.performKeyEquivalent(with:event) && !send {RestartFixture.fail("Pi shortcut "+char)}
            try await Task.sleep(for:.milliseconds(190))
        }
        try await press("r",15)
        try await press("]",30)
        try await press("\r",36)
        guard sends == 0 else {RestartFixture.fail("Pi unconfirmed history")}
        try await press("h",4)
        try await press("[",33)
        try await press("]",30)
        try await press("\r",36)
        guard sends == 0 else {RestartFixture.fail("Pi stale approval")}
        try await press("h",4)
        try await press("\r",36)
        guard sends == 1 else {RestartFixture.fail("Pi approval did not send")}
        print("PASS Pi resume panel / same ID provider switch / stale approval cleared / one callback")
    }
}
#endif
