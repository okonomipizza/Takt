import SwiftUI

struct BranchTree: View {
    let history: History
    let accent: Color
    var reviewMerge:()->Void = {}
    var recentChild:ThreadNode?
    var revisit:()->Void = {}
    private var collapsed:Set<String> {history.collapsed}
    let apply: (History.Action)->Void
    private func connectors(_ row:BranchOutline.Row) -> some View {
        Canvas {context,size in
            let depth = min(row.depth,4)
            guard depth > 0 else {return}
            var path = Path()
            for level in 1...depth {
                let x = CGFloat(level-1)*16+8
                let continues = row.guides.contains(level)
                if level == depth || continues {
                    path.move(to:CGPoint(x:x,y:-1))
                    path.addLine(to:CGPoint(x:x,y:continues ? size.height+1:size.height/2))
                }
                if level == depth {
                    path.move(to:CGPoint(x:x,y:size.height/2))
                    path.addLine(to:CGPoint(x:x+9,y:size.height/2))
                }
            }
            context.stroke(path,with:.color(.secondary.opacity(0.42)),lineWidth:1)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }

    var body: some View {
        let outline = BranchOutline(history)
        let rows = outline.rows
        VStack(alignment:.leading,spacing:6) {
            FollowingScroll(selection:outline.selection) {
                VStack(spacing:2) {
                    ForEach(rows) { row in
                        let node = row.node
                        let inside = outline.selection == node.id && history.current?.id != node.id
                        let active = history.current == node
                        HStack(spacing:6) {
                            if row.hasChildren {
                                Button {
                                    if let current = history.current {
                                        apply(.fold(current,node.id,!collapsed.contains(node.id)))
                                    }
                                } label: {
                                    Image(systemName:collapsed.contains(node.id) ? "chevron.right":"chevron.down").frame(width:16)
                                }.accessibilityLabel(node.title + (row.hidden > 0 ? "を展開":"を折り畳む"))
                                 .help(row.hidden > 0 ? "分岐を展開 · "+String(row.hidden)+"件":"分岐を折り畳む")
                            } else { Color.clear.frame(width:16,height:1) }
                            Button {apply(.select(node.id))} label: {
                                HStack {
                                    Image(systemName:active ? "smallcircle.filled.circle":"circle")
                                    Text(node.title).lineLimit(1)
                                    if row.hidden > 0 {
                                        Text("+\(row.hidden)").font(.caption.monospacedDigit())
                                            .accessibilityLabel("非表示の分岐 \(row.hidden)件")
                                    }
                                    Spacer(minLength:2)
                                    if inside {
                                        Label("現在地",systemImage:"arrow.turn.down.right").font(.caption).foregroundStyle(accent).fixedSize()
                                            .help(history.current?.title ?? "")
                                    } else if let purpose = node.purpose {
                                        Text(purpose.label).font(.caption).foregroundStyle(.secondary).fixedSize()
                                    }
                                }.padding(7).contentShape(Rectangle())
                            }.foregroundStyle(active ? accent : .primary)
                             .background(active ? accent.opacity(0.13) : .clear,in:RoundedRectangle(cornerRadius:9))
                        }.padding(.leading,CGFloat(min(row.depth,4))*16)
                         .background {connectors(row)}.id(node.id)
                    }
                }
            }.frame(height:min(136,CGFloat(rows.count)*35))
            if let recentChild {
                Button(action:revisit) {
                    HStack(spacing:6) {
                        Image(systemName:"arrow.right")
                        Text(verbatim:recentChild.title).lineLimit(1)
                        Spacer(minLength:4)
                        Text("⌥⌘→").font(.caption).foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.foregroundStyle(accent).help("直前の分岐へ進む")
                 .accessibilityLabel("分岐へ進む · "+recentChild.title)
            }
            if let child = history.current, let parent = history.parent {
                HStack {
                    Button("← 親へ"){apply(.select(parent.id))}
                        .keyboardShortcut(.leftArrow,modifiers:[.command,.option])
                    Spacer()
                    Button(history.alreadyMerged ? "合流済み":"合流を確認",action:reviewMerge)
                        .keyboardShortcut("m",modifiers:[.command,.option,.shift])
                        .disabled(child.fork == child.head || history.alreadyMerged)
                }.foregroundStyle(accent)
            }
        }.buttonStyle(.plain).padding(10).lens()

    }
}

struct AlternativeDialog:View {
    let plan:Alternative
    let create:()->Void
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("別案用の作業ツリーを作成").font(.title2.bold())
            Text("現在の Git リポジトリの HEAD から、ブランチに属さない作業ツリーを作ります。未コミットの変更はコピーされません。")
            Text(verbatim:plan.workspace+"\n↓\n"+plan.destination.path)
                .font(.callout.monospaced()).textSelection(.enabled)
            Text("この会話の枝だけで使用します。Codex による編集は変更ごとに確認します。会話の合流や削除ではコードを統合したり、作業ツリーを削除したりしません。")
            HStack {
                Button("キャンセル"){dismiss()}.keyboardShortcut(.cancelAction)
                Spacer()
                Button("作成"){dismiss();create()}.buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width:460)
    }
}

struct MergePanel:View {
    let source,target:ThreadNode
    let messages:[Message]
    var lastMergedHead:String? = nil
    var service:MergeSummary? = nil
    let apply:(String)->Void
    @Environment(\.dismiss) private var dismiss
    @LocalState private var mode:MergeMode = .summary
    @LocalState private var selected:Set<String> = []
    @LocalState private var edits:[MergeMode:String] = [:]
    @LocalState private var reviewing = false
    @LocalState private var generating = false
    @LocalState private var previous:String?
    @LocalState private var includeEarlier = false
    @LocalState private var otherEdits:[MergeMode:String] = [:]
    @LocalState private var otherSelected:Set<String> = []
    @LocalState private var otherPrevious:String?
    @LocalState private var choosingMessages = false
    private var range:MergeRange {MergeRange(source:source,messages:messages,after:lastMergedHead)}
    private var own:[Message] {includeEarlier ? range.all : range.additions}
    private var scopeChoice:Binding<Bool> {
        Binding(get:{includeEarlier},set:{value in
            guard value != includeEarlier else {return}
            let held = (edits,selected,previous)
            edits = otherEdits; selected = otherSelected; previous = otherPrevious
            (otherEdits,otherSelected,otherPrevious) = held
            includeEarlier = value
        })
    }
    private var picking:Bool {mode == .selected || mode == .decisions}
    private var text:String {edits[mode] ?? mode.draft(source:source,messages:own,selected:selected)}
    private var count:Int {picking ? selected.count : own.count}

    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Label("会話を合流",systemImage:"arrow.triangle.merge").font(.title2.bold())
            Text(verbatim:source.title+"  →  "+target.title).lineLimit(2)
            if lastMergedHead != nil {
                Picker("対象範囲",selection:scopeChoice) {
                    Text("前回の合流後 · "+String(range.additions.count)+"件").tag(false)
                    Text("分岐後すべて · "+String(range.all.count)+"件").tag(true)
                }.pickerStyle(.segmented).disabled(reviewing)
            }
            Picker("渡す内容",selection:$mode) {
                ForEach(MergeMode.allCases,id:\.self){value in Text(value.rawValue).tag(value)}
            }.pickerStyle(.segmented).disabled(reviewing)
            if picking && !reviewing {
                HStack {
                    Button("番号で選ぶ",systemImage:"mic"){choosingMessages = true}
                        .keyboardShortcut("d",modifiers:[.command,.shift]).disabled(own.isEmpty)
                    Spacer()
                    Button("選択を解除"){selected.removeAll()}.disabled(selected.isEmpty)
                }
                Text(mode == .decisions ? "決定事項として残す発言を選んでください。次の画面で箇条書きを編集できます。":"親に渡す発言を選んでください。発言順で並びます。").font(.callout)
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:10) {
                        ForEach(Array(own.enumerated()),id:\.element.id){index,message in
                            Toggle(isOn:Binding(get:{selected.contains(message.id)},set:{on in
                                if on {selected.insert(message.id)} else {selected.remove(message.id)}
                            })) {
                                VStack(alignment:.leading,spacing:4) {
                                    Text(String(index+1)+" · "+message.speaker).font(.caption.bold()).foregroundStyle(.secondary)
                                    Text(verbatim:message.body).fixedSize(horizontal:false,vertical:true)
                                }
                            }.toggleStyle(.checkbox)
                            Divider()
                        }
                    }.padding(10)
                }.frame(height:215).background(.primary.opacity(0.04),in:RoundedRectangle(cornerRadius:10))
            } else {
                Text(mode == .reference ? "本文を複製せず、合流時点の会話への参照を残します。下の表示名を編集できます。" :
                    mode == .summary ? "親に残す要約を編集してください。" :
                    "親に追加する内容を確認してください。元の発言は変わりません。").font(.callout)
                let draft = Binding(get:{text},set:{edits[mode]=$0})
                BranchDictation(purpose:mode == .reference ? .reference : .conclusion,draft:draft)
                TextEditor(text:draft).font(.body)
                    .scrollContentBackground(.hidden).padding(8).frame(height:215)
                    .background(.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:10))
            }
            if mode == .summary {
                HStack {
                    Button("Agent に要約を依頼…",systemImage:"sparkles"){generating=true}.disabled(service == nil)
                    if service == nil {Text("Takt Server 未接続").foregroundStyle(.secondary)}
                    Spacer()
                    if let previous {
                        Button("採用前に戻す"){edits[.summary]=previous;self.previous=nil}
                    }
                }
            }
            Text("対象の発言 "+String(own.count)+" 件 · 合流ではコードを変更せず、外部送信もしません。")
                .foregroundStyle(.secondary).font(.caption)
            HStack {
                Button("キャンセル"){dismiss()}.keyboardShortcut(.cancelAction)
                Spacer()
                if picking && !reviewing {
                    Button(String(count)+" 件を確認"){edits[mode]=nil;reviewing=true}
                        .disabled(count == 0).buttonStyle(.borderedProminent)
                } else {
                    if reviewing {Button("選び直す"){reviewing=false}.help("次に確認すると選択した発言から下書きを作り直します")}
                    Button("合流する"){apply(text)}.buttonStyle(.borderedProminent)
                        .disabled(text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }
        }.padding(22).frame(width:510)
        .modifier(BranchRecordingKey(purpose:mode == .reference ? .reference : .conclusion,
                                     draft:Binding(get:{text},set:{edits[mode]=$0}),
                                     enabled:(!picking || reviewing) && !generating && !choosingMessages))
        .sheet(isPresented:$choosingMessages) {
            let choices = OperationRequest.mergeTargets(own)
            SpokenTargetPicker(options:choices,multiple:true) {ids in
                guard picking,!reviewing,choices == OperationRequest.mergeTargets(own),
                      ids.isSubset(of:Set(own.map(\.id))) else {return}
                selected.formUnion(ids)
            }
        }
        .sheet(isPresented:$generating) {
            if let service {
                SummaryRequestPanel(service:service,source:source,target:target,messages:own){value in
                    previous = text
                    edits[.summary] = value
                    generating = false
                }
            }
        }
    }
}

struct MergeSourcePanel:View {
    let snapshot:MergeSnapshot
    let source:ThreadNode?
    let open:()->Void
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text(verbatim:"合流時の会話 · "+snapshot.title).font(.headline)
            if let source,source.head != snapshot.messages.last?.id {
                Label("合流後に続きがあります。ここには合流時点の発言だけを表示しています。",systemImage:"clock.arrow.circlepath")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            ScrollView {
                LazyVStack(alignment:.leading,spacing:12) {
                    ForEach(snapshot.messages){message in
                        Text(message.speaker).font(.caption.bold()).foregroundStyle(.secondary)
                        Text(verbatim:message.body).textSelection(.enabled)
                        Divider()
                    }
                }
            }.frame(height:310)
            HStack {
                Button("閉じる"){dismiss()}.keyboardShortcut(.cancelAction)
                Spacer()
                if source != nil {
                    Button("合流元の分岐へ移動",action:open).keyboardShortcut(.rightArrow,modifiers:[.option,.command])
                }
            }
        }.padding(22).frame(width:510)
    }
}

struct SummaryRequestPanel:View {
    let service:MergeSummary
    let source,target:ThreadNode
    let messages:[Message]
    let adopt:(String)->Void
    @Environment(\.dismiss) private var dismiss
    @LocalState private var agent = Harness.codex
    @LocalState private var pi = PiPickerState(nil)
    private var destination:String {
        agent == .pi ? "Pi · "+(pi.selectedModel?.title ?? "既定モデル") : "Codex · 設定済みモデル"
    }
    @LocalState private var omitted:Set<String> = []
    @LocalState private var confirmed:String?
    @LocalState private var answer:String?
    @LocalState private var failure = ""
    @LocalState private var running:Task<Void,Never>?
    private var selected:Set<String> {Set(messages.map(\.id)).subtracting(omitted)}

    private func generate(_ body:String) {
        let ids = selected
        failure = ""
        running = Task {
            defer {running=nil}
            do {
                answer = try await service.generate(agent,model:agent == .pi ? pi.selectedModel:nil,source:source,target:target,selected:ids,confirmed:body)
            } catch {
                failure = Task.isCancelled ? "中断しました。送信済みの処理は完了する場合があります。":error.localizedDescription
            }
        }
    }

    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Text(answer == nil ? "合流用の要約を依頼":"要約の候補").font(.headline)
            Text(verbatim:(service.folder?.label ?? "この Mac")+"  /  "+service.root.path)
                .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            if let answer {
                ScrollView {Text(verbatim:answer).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)}
                    .frame(height:260)
                Text("採用後に編集できます。親への合流は別途確認します。").font(.caption)
            } else if let confirmed {
                Text(verbatim:destination+" に次の内容を送ります。利用料が発生する場合があります。").font(.callout)
                Text(agent == .codex ? "Codex は読み取り専用でファイルを参照できます。":"Pi の組み込みツールと拡張の自動読み込みはオフです。").font(.caption)
                ScrollView {Text(verbatim:confirmed).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)}
                    .frame(height:230)
            } else {
                Picker("宛先",selection:$agent) {
                    ForEach(Harness.allCases,id:\.self){Text($0.rawValue).tag($0)}
                }.pickerStyle(.segmented)
                if agent == .pi {
                    PiModelPicker(state:$pi,inspect:{model in
                        try await service.rex.inspectPiModel(root:service.root,session:service.connection.session,remote:service.folder,model:model)
                    }) {
                        try await service.rex.piModels(root:service.root,session:service.connection.session,remote:service.folder)
                    }
                }
                Text("送信する発言を選んでください。親の発言や入力中の下書きは含みません。").font(.callout)
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:10){
                        ForEach(messages){message in
                            Toggle(isOn:Binding(get:{!omitted.contains(message.id)},set:{value in
                                if value {omitted.remove(message.id)} else {omitted.insert(message.id)}
                            })) {
                                Text(verbatim:message.speaker+" · "+message.body).lineLimit(4)
                            }.toggleStyle(.checkbox)
                            Divider()
                        }
                    }
                }.frame(height:230)
            }
            if !failure.isEmpty {Text(failure).font(.callout).foregroundStyle(.red).lineLimit(3)}
            HStack {
                if let running {
                    ProgressView().controlSize(.small)
                    Text("要約を作成中…")
                    Spacer()
                    Button("中断"){running.cancel()}.keyboardShortcut(.cancelAction)
                } else {
                    Button("キャンセル"){dismiss()}.keyboardShortcut(.cancelAction)
                    Spacer()
                    if let answer {
                        Button("下書きに採用"){adopt(answer)}.buttonStyle(.borderedProminent)
                    } else if let confirmed {
                        Button("選び直す"){self.confirmed=nil;failure=""}
                        Button("送信"){generate(confirmed)}.buttonStyle(.borderedProminent)
                    } else {
                        Button("送信内容を確認"){
                            do {confirmed = try MergeSummary.prompt(messages,source:source,selected:selected);failure=""}
                            catch {failure=error.localizedDescription}
                        }.disabled(selected.isEmpty || (agent == .pi && !pi.ready))
                    }
                }
            }
        }.padding(22).frame(width:470).interactiveDismissDisabled(running != nil)
        .onAppear {
            do {pi = PiPickerState(try service.previousModel(source))}
            catch {failure = error.localizedDescription}
        }
        .onDisappear{running?.cancel()}
    }
}

struct BranchDictation:View {
    let purpose:BranchSpeech
    @Binding var draft:String
    @LocalState private var open = false

    var body:some View {
        Button("音声入力",systemImage:"mic"){open = true}
            .sheet(isPresented:$open) {
                BranchRecording(purpose:purpose,original:draft){value in
                    draft = value
                    open = false
                }
            }
    }
}

private struct BranchRecording:View {
    let purpose:BranchSpeech
    let original:String
    let apply:(String)->Void
    @StateObject private var speech = Dictation()
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        BranchTranscript(purpose:purpose,original:original,speech:speech,cancel:{dismiss()},apply:apply)
            .task {if !Task.isCancelled {await speech.start()}}
            .onDisappear {speech.cancel()}
    }
}

@MainActor final class BranchCapture:ObservableObject {
    struct Target {
        let purpose:BranchSpeech
        let original:String
    }
    @Published private(set) var target:Target?
    let speech = Dictation()

    func begin(_ purpose:BranchSpeech,draft:String) {
        guard target == nil,!speech.busy else {return}
        target = Target(purpose:purpose,original:draft)
        speech.requestStart()
    }
    func release() {
        guard target != nil,!speech.finishing,!speech.finalized else {return}
        if speech.recording {speech.finish()}
        else if speech.busy || speech.status.isEmpty {cancel()}
    }
    func cancel() {
        target = nil
        speech.cancel()
    }
    func accept(_ value:String,purpose:BranchSpeech,draft:Binding<String>) {
        guard let target,target.purpose == purpose,target.original == draft.wrappedValue,
              speech.finalized,!speech.busy else {return}
        let text = speech.transcript
        guard purpose.draft(text,finalized:true) == value ||
              purpose.draft(text,finalized:true,appendTo:target.original) == value else {return}
        draft.wrappedValue = value
        cancel()
    }
}

struct BranchRecordingKey:ViewModifier {
    let purpose:BranchSpeech
    @Binding var draft:String
    var enabled = true
    @StateObject private var capture = BranchCapture()

    func body(content:Content)->some View {
        ZStack {
            content.disabled(capture.target != nil).opacity(capture.target == nil ? 1:0)
                .accessibilityHidden(capture.target != nil)
            if let target = capture.target {
                BranchTranscript(purpose:target.purpose,original:target.original,speech:capture.speech,
                                 cancel:capture.cancel,apply:{value in
                    if enabled {capture.accept(value,purpose:purpose,draft:$draft)}
                })
            }
        }
        .background {
            HoldInput(active:capture.target != nil,ready:enabled && capture.target == nil,
                      start:{capture.begin(purpose,draft:draft)},finish:capture.release,cancel:capture.cancel)
        }
        .onChange(of:draft) {_,value in
            if let target = capture.target,target.original != value {capture.cancel()}
        }
        .onDisappear {capture.cancel()}
    }
}

struct BranchTranscript:View {
    let purpose:BranchSpeech
    let original:String
    @ObservedObject var speech:Dictation
    let cancel:()->Void
    let apply:(String)->Void
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Label(purpose.heading,systemImage:"waveform")
                .font(.headline)
            Text(speech.status).foregroundStyle(.secondary)
            ScrollView {
                Text(verbatim:speech.displayText).frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
            }.padding(10).frame(height:104).background(.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:10))
            Text("反映先は下書きです。内容を確認してから操作を確定してください。").font(.caption)
            let result = purpose.draft(speech.transcript,finalized:speech.finalized)
            if speech.finalized && result == nil {
                Text(purpose == .visualComment ? "コメントは空欄を避け16 KB以内にしてください。" : !purpose.allowsAppend ? "名前は1〜500文字にしてください。" : "有効な音声を認識できませんでした。").foregroundStyle(.orange)
            }
            HStack {
                Button("取り消す",action:cancel).keyboardShortcut(.cancelAction)
                Spacer()
                if speech.recording {
                    Button("録音を終了",systemImage:"stop.fill"){speech.finish()}
                } else if !speech.busy {
                    Button("録り直す"){speech.requestStart()}
                    if let result {
                        Button(original.isEmpty ? "反映" : "置き換え"){apply(result)}
                        if purpose.allowsAppend,!original.isEmpty,
                           let added = purpose.draft(speech.transcript,finalized:speech.finalized,appendTo:original) {
                            Button("追記"){apply(added)}
                        }
                    }
                }
            }
        }.frame(width:400).padding(20)
    }
}
