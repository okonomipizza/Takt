import SwiftUI
struct VoiceOperationTest:View {
    var compare:((String)->Void)? = nil
    @StateObject private var voice = Dictation()
    @LocalState private var text = ""
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            Text("この Mac で操作判定を試す").font(.headline)
            Text("録音した声を日本語に変換し、端末内で判定します。この欄では外部送信や操作の実行はありません。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                Button(voice.recording ? "録音停止":"音声入力"){
                    if voice.recording {voice.finish()} else {voice.requestStart()}
                }.disabled(voice.busy && !voice.recording)
                TextField("例：差分を見せて",text:$text).disabled(voice.busy)
                Button("クリア"){voice.cancel();text=""}.disabled(!voice.busy && text.isEmpty && voice.status.isEmpty)
            }
            if !voice.status.isEmpty {Text(voice.status).font(.caption)}
            if !voice.previewText.isEmpty {Text(verbatim:voice.previewText).lineLimit(2).truncationMode(.head)}
            if !voice.busy && !text.isEmpty {
                let request = OperationRequest.parse(text,spoken:voice.finalized && voice.transcript == text)
                Text(verbatim:request.intent == .unknown ? "端末内で判定できません。操作を一つに絞ってください。" :
                    request.intent.title + (request.name.isEmpty ? "" : " · "+request.name))
                    .fixedSize(horizontal:false,vertical:true)
                if let compare,voice.finalized,voice.transcript == text {
                    Button("文字起こしを下のテスト文にコピー"){compare(text)}
                    Text("コピーだけでは送信しません。").font(.caption)
                }
            }
        }.onChange(of:voice.transcript){_,value in text=value}
        .onDisappear {voice.cancel()}
    }
}

struct JevPreferences:View {
    @AppStorage("jev.evaluate") var evaluation=false
    @AppStorage("jev.enabled") var enabled=false
    @AppStorage("jev.model") var savedModel="jev-latest"
    @LocalState var trial = JevTrial()
    private var key:String {trial.key}
    private var model:String {trial.selected(savedModel)}
    private var modelInput:Binding<String> {
        Binding(get:{model},set:{value in
            if key.isEmpty {savedModel = value} else {trial.model = value}
        })
    }
    private var keyInput:Binding<String> {
        Binding(get:{key},set:{value in
            if value.isEmpty {trial = JevTrial()} else {trial.key = value}
            choices = []
            status = ""
        })
    }
    @LocalState var status=""
    @LocalState var choices:[String]=[]
    @StateObject private var lookup = JevOperation()
    @LocalState var presence:JevKey.Presence? = nil
    @LocalState private var replacing=false
    private func saveKey(replacing:Bool) {
        do {
            savedModel = try trial.save(current:savedModel,replacing:replacing,store:JevKey.store)
            choices=[]; trial = JevTrial(); presence = .saved
            status = replacing ? "キーを置き換えました。" : "保存しました。"
        } catch {presence = JevKey.presence();status=error.localizedDescription}
    }
    @LocalState var removing=false
    @LocalState private var testing = false
    @LocalState private var sampleIndex = 0
    @LocalState private var customText = ""
    private var trialKey:String? {key.isEmpty ? nil:key}
    private var canTest:Bool {key.isEmpty ? presence == .saved : (try? JevKey.validated(key)) != nil}
    private var custom:Bool {sampleIndex == JevSample.examples.count}
    private var sample:JevSample {custom ? JevSample(text:customText) : JevSample.examples[sampleIndex]}
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            VoiceOperationTest { transcript in
                guard !lookup.waiting else {return}
                sampleIndex = JevSample.examples.count
                customText = transcript
                status = ""
            }.disabled(lookup.waiting)
            Divider()
            Toggle("Jev に操作の候補を問い合わせる",isOn:$enabled)
            Text("Takt 操作でローカル判定できない指示は、音声の確定時、または手入力の送信時に、指示文と操作候補を TypeSafe AI に送ります。音声データ・会話履歴・引用は添付しません。利用料が発生する場合があります。").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Toggle("図解と Preview の手動評価を有効にする",isOn:$evaluation)
            HStack {
                Text("api.typesafe.ai").font(.caption.monospaced())
                Spacer()
                Text("Keychain · "+(presence?.rawValue ?? "確認中")).font(.caption)
                Button {presence = JevKey.presence();choices=[];status=""} label:{Image(systemName:"arrow.clockwise")}
                    .help("保存状態を再確認").accessibilityLabel("キーの保存状態を再確認").disabled(lookup.waiting)
            }.onAppear {if presence == nil {presence = JevKey.presence()}}
            SecureField("新しい API キー",text:keyInput).disabled(lookup.waiting)
            if !key.isEmpty {
                Text(canTest ? "入力中のキーとモデルは試用中です。保存すると、両方が通常の操作に反映されます。" : "キーの形式を確認してください。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            HStack {
                Button(presence == .saved ? "キーを置き換える…" : "Keychain に保存"){
                    if presence == .saved {replacing=true} else {saveKey(replacing:false)}
                }.disabled(key.isEmpty || !canTest || model.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || presence == nil || presence == .unavailable)
                 .alert("保存済みの Jev キーを置き換えますか？",isPresented:$replacing) {
                    Button("キャンセル",role:.cancel){}
                    Button("置き換える",role:.destructive){saveKey(replacing:true)}
                 } message:{Text("操作判定と図解・Preview の評価に新しいキーとモデル「\(model)」を使います。元のキーは Takt から復元できません。")}
                if key.isEmpty {
                    Button("削除",role:.destructive){removing=true}.disabled(presence != .saved)
                } else {
                    Button("入力を破棄"){keyInput.wrappedValue=""}
                }
            }.disabled(lookup.waiting)
            Divider()
            TextField("モデル",text:modelInput).disabled(lookup.waiting)
            if !choices.isEmpty {
                Menu("利用可能なモデルから選ぶ") {
                    ForEach(choices,id:\.self){name in Button(name){modelInput.wrappedValue=name}}
                }.disabled(lookup.waiting)
            }
            if lookup.waiting {
                HStack {
                    ProgressView().controlSize(.small)
                    Button("確認を中止"){lookup.cancel();status="応答待ちを中止しました。"}
                }
            } else {
                Button(key.isEmpty ? "保存したキーでモデル一覧を取得":"入力中のキーでモデル一覧を取得"){
                    let trial = trialKey
                    choices=[];status="モデル一覧を取得中…"
                    lookup.start(work:{try await JevClient().models(trialKey:trial)},success:{names in
                        choices = Array(Set(names)).sorted()
                        status = choices.isEmpty ? "利用可能なモデルがありません。" : "一覧取得成功・モデル \(choices.count) 件"
                    },failure:{status=$0})
                }.disabled(!canTest)
            }
            Divider()
            VStack(alignment:.leading,spacing:8) {
                Text("日本語の操作判定テスト").font(.headline)
                Picker("テスト文",selection:$sampleIndex) {
                    ForEach(JevSample.examples.indices,id:\.self){i in Text(JevSample.examples[i].text).tag(i)}
                    Text("自分の言葉で試す").tag(JevSample.examples.count)
                }
                if custom {
                    TextField("操作したい内容を入力",text:$customText,axis:.vertical).lineLimit(1...4)
                    Text("入力中はこの Mac 内で判定します。機密情報は入力しないでください。").font(.caption)
                    if customText.count > 500 {Text("500文字以内にしてください。").foregroundStyle(.orange)}
                }
                if sample.valid {Text("ローカル判定 · "+sample.localTitle).font(.callout)}
                HStack {
                    if let expected = sample.expected {
                        Text("想定 · "+(expected == .unknown ? "保留":expected.title)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    JevPayloadButton(model:model,text:sample.text)
                    Button("Jev で試す…"){testing = true}
                        .disabled(!canTest || !sample.valid || model.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }.disabled(lookup.waiting)
            Text(status).font(.callout).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
        }.onChange(of:sampleIndex){_,_ in status=""}
         .onChange(of:customText){_,_ in status=""}
         .onChange(of:model){_,_ in lookup.cancel();status=""}
         .alert("Jev にテスト文を1件送信しますか？",isPresented:$testing) {
            Button("キャンセル",role:.cancel){}
            Button("送信して判定"){
                let selected = model,example = sample,trial = trialKey
                status = "判定を確認中…"
                lookup.start(work:{
                    try await example.check(model:selected){body in try await JevClient().request(body:body,trialKey:trial)}
                },success:{result in status=result},failure:{status=$0})
            }
        } message:{
            Text(verbatim:(key.isEmpty ? "保存済みのキーを使用します。\n":"入力中のキーを保存せずに使用します。\n")+"送信先  api.typesafe.ai\nモデル  "+model+"\nテスト文  「"+sample.text+"」\nテスト文と操作候補、判定用の指示を送ります。料金が発生する場合があります。操作は実行しません。")
        }.onDisappear {lookup.cancel();trial = JevTrial();choices=[];status=""}.confirmationDialog("保存した Jev のキーを削除しますか？",isPresented:$removing) {
            Button("削除",role:.destructive){
                do {try JevKey.remove();presence = .missing;trial = JevTrial();enabled=false;evaluation=false;choices=[];status="削除しました。"}catch{status=error.localizedDescription}
            }
        }
    }
}

struct SpokenTargetPicker:View {
    let options:[OperationRequest.Target]
    var multiple = false
    var referencePinned:Bool? = nil
    let select:(Set<String>)->Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var voice = Dictation()
    @LocalState private var recordingTask:Task<Void,Never>?
    @LocalState var text = ""
    @LocalState private var directID:String?
    private var matches:Set<String> {
        if let directID {return options.contains(where:{$0.id == directID}) ? [directID]:[]}

        if multiple {return OperationRequest.spokenMessages(text,in:options) ?? []}
        if let id = OperationRequest.spokenTarget(text,in:options) {return [id]}
        return []
    }
    static func nextNumber(count:Int,current:Int?,step:Int)->Int? {
        guard count > 0 else {return nil}
        guard let current else {return step < 0 ? count : 1}
        return min(count,max(1,current+step))
    }
    private func move(_ step:Int) {
        guard !voice.busy,!multiple else {return}
        let current = options.firstIndex{matches.contains($0.id)}.map{$0+1}
        if let n = Self.nextNumber(count:options.count,current:current,step:step) {toggle(n-1)}
    }
    private var title:String {
        if let referencePinned {return referencePinned ? "どの箇所を固定しますか？":"どの箇所を引用しますか？"}
        return multiple ? "合流する発言を選ぶ":"対象を選ぶ"
    }
    private func toggle(_ index:Int) {
        guard multiple else {directID = options[index].id; text = String(index+1)+"番";return}
        var ids = matches
        let id = options[index].id
        if !ids.insert(id).inserted {ids.remove(id)}
        text = options.indices.filter{ids.contains(options[$0].id)}.map{String($0+1)+"番"}.joined(separator:"と")
    }
    private func start() {
        directID = nil
        text = ""
        recordingTask = Task { @MainActor in
            guard !Task.isCancelled else {return}
            await voice.start()
        }
    }
    private func cancel() {
        recordingTask?.cancel()
        voice.cancel()
        directID = nil
        text = ""
    }
    var body:some View {
        let chosen = matches
        VStack(alignment:.leading,spacing:12) {
            Text(title).font(.title2.bold())
            if !multiple {
                Text(referencePinned == nil ? "⌥⌘↑↓ で移動 · Return で対象を選択 · Esc で取消" : "⌥⌘↑↓ で選択 · Return で入力欄に追加 · Esc で取消").font(.caption).foregroundStyle(.secondary)
            }
            Text(multiple ? "「1番と3番」「2番から5番まで」のように話してください。番号はこの Mac で認識します。" : options.contains(where:{!$0.names.isEmpty}) ? "「2番」のように番号か登録名を話してください。音声はこの Mac 内で認識します。" : "「2番」のように番号を話してください。音声はこの Mac 内で認識します。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                Button(voice.recording ? "録音停止" : "音声入力") {
                    if voice.recording {voice.finish()} else {start()}
                }.keyboardShortcut("d",modifiers:[.command,.shift]).disabled(voice.busy && !voice.recording)
                TextField(multiple ? "例　1番と3番":options.contains(where:{!$0.names.isEmpty}) ? "番号または名前":"例　2番",text:Binding(get:{text},set:{directID = nil;text = $0})).disabled(voice.busy)
            }
            if voice.busy {Text(verbatim:voice.status+" "+voice.displayText).lineLimit(2)}
            else if !text.isEmpty && matches.isEmpty {
                Text(multiple ? "番号の重複や範囲を確認してください。":"対象を一つに絞れません。番号を確認してください。").foregroundStyle(.orange)
            } else if text.isEmpty && !voice.status.isEmpty {Text(verbatim:voice.status)}
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:4) {
                        ForEach(Array(options.enumerated()),id:\.element.id) { index,item in
                            Button {
                                if referencePinned != nil {select([item.id]);dismiss()}
                                else {toggle(index)}
                            } label:{
                                HStack(alignment:.top) {
                                    Text(String(index+1)).monospacedDigit().foregroundStyle(.secondary)
                                    Text(verbatim:item.label).font(referencePinned == nil ? .body:.callout.monospaced()).lineLimit(referencePinned == nil ? nil:5).fixedSize(horizontal:false,vertical:true)
                                    Spacer()
                                    if chosen.contains(item.id) {Image(systemName:"checkmark").foregroundStyle(Color.accentColor)}
                                }.padding(8).background(Color.accentColor.opacity(chosen.contains(item.id) ? 0.18:0.04),in:RoundedRectangle(cornerRadius:10))
                            }.buttonStyle(.plain).disabled(voice.busy).id(item.id)
                        }
                    }
                }.frame(height:200).onChange(of:chosen){_,ids in if let id = options.first(where:{ids.contains($0.id)})?.id {reader.scrollTo(id,anchor:.center)}}
            }
            HStack {
                Button("キャンセル"){dismiss()}.keyboardShortcut(.cancelAction)
                Spacer()
                Button(referencePinned != nil ? "入力欄に追加":multiple ? String(chosen.count)+"件を選択に追加":"対象を選択"){
                    let selection = matches
                    guard !selection.isEmpty,!voice.busy else {return}
                    select(selection)
                    dismiss()
                }
                    .keyboardShortcut(.defaultAction).disabled(voice.busy || matches.isEmpty)
            }
        }.padding(20).frame(width:referencePinned == nil ? 410:480)
        .background {
            if !multiple {
                HStack {
                    Button("前の候補"){move(-1)}.keyboardShortcut(.upArrow,modifiers:[.option,.command])
                    Button("次の候補"){move(1)}.keyboardShortcut(.downArrow,modifiers:[.option,.command])
                }.opacity(0).accessibilityHidden(true).disabled(voice.busy)
            }
            HoldInput(active:voice.busy && !voice.finishing,ready:!voice.busy,start:start,finish:{
                if voice.recording {voice.finish()} else if !voice.finishing {cancel()}
            },cancel:cancel)
        }
        .onChange(of:voice.busy){_,busy in if !busy && voice.finalized {directID = nil;text = voice.transcript}}
        .onDisappear {cancel()}
    }
}

struct CommandInput:View {
    var confirmTick = 0
    var cancel:()->Void = {}
    var queryJev = false
    var hints = OperationHints()
    @LocalState private var modelHint:TaktIntent?
    private var suggestions:[TaktIntent] {
        guard transcriptState.ready,!input.isEmpty,parsed.intent == .unknown ||
            (parsed.intent == .openSession && parsed.targets(library,hosts:hosts,history:history,tree:tree).isEmpty)
            else {return []}
        return hints.choices(input,model:modelHint)
    }
    private func pick(_ intent:TaktIntent) {
        classifier.cancel()
        message = ""
        target = ""
        result = intent
    }
    @ViewBuilder private var suggestionRows:some View {
        let items = suggestions
        if !items.isEmpty {
            VStack(alignment:.leading,spacing:5) {
                Text("近い操作を選択").font(.caption).foregroundStyle(.secondary)
                ForEach(items,id:\.rawValue) {item in
                    Button {pick(item)} label:{
                        HStack(spacing:8) {
                            Image(systemName:result == item ? "checkmark.circle.fill":"circle")
                                .foregroundStyle(result == item ? Color.accentColor:Color.secondary)
                            Text(item.title).lineLimit(2)
                            Spacer()
                            if item == modelHint {Text("Jev").font(.caption).foregroundStyle(.secondary)}
                        }.padding(.horizontal,10).padding(.vertical,6)
                        .background(result == item ? Color.accentColor.opacity(0.16):Color.secondary.opacity(0.08),in:RoundedRectangle(cornerRadius:9))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }
    var spokenSeed:String? = nil
    @AppStorage("jev.enabled") var enabled=false
    @AppStorage("jev.model") var model="jev-latest"
    var input=""
    @LocalState var message=""
    @LocalState var result:TaktIntent = .unknown
    @StateObject private var classifier = JevOperation()
    private var waiting:Bool {classifier.waiting}
    let library:Library
    let hosts:[RexHost]
    let history:History
    var tree:[OperationRequest.TreeItem] = []
    let apply:(TaktIntent,String)->Void
    @LocalState private var target = ""
    private func classify() {
        guard enabled,!waiting,input.count<=500,!model.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return}
        guard transcriptState.ready else {return}
        let text = input,selected = model
        modelHint = nil
        message = ""
        classifier.start(work:{try await JevClient().classify(model:selected,text:text)},success:{decision in
            guard enabled,model == selected,input == text else {return}
            let candidate = decision.intent == .unknown ? decision.suggestion:decision.intent
            modelHint = candidate
            result = .unknown
            message = suggestions.isEmpty ? "該当する操作がありません。操作一覧から選んでください。" : ""
        },failure:{message=$0+" 操作を手動で選択できます。"})
    }
    private func resetClassification() {
        classifier.cancel()
        modelHint=nil
        result = parsed.intent
        target = ""
        message = ""
    }
    private var transcriptState:CommandTranscript {
        spokenSeed == input && !input.isEmpty ? .spoken:.typed
    }
    private var parsed:OperationRequest {transcriptState.parse(input)}
    private var request:OperationRequest {result == parsed.intent ? parsed : OperationRequest(intent:result)}
    private var options:[OperationRequest.Target] {request.targets(library,hosts:hosts,history:history,tree:tree)}
    private var chosen:String {
        if result == .selectLines || result == .explainLines || result == .editLines {return request.name}
        return request.resolvedTarget(options,parsed:parsed,input:input,selection:target)
    }
    private var valid:Bool {
        guard transcriptState.ready else {return false}
        if result == .editLines {return NumberedSelection.edit(chosen) != nil}
        if result == .explainLines {return NumberedSelection.explanation(chosen) != nil}
        if result == .selectLines {return NumberedSelection(chosen) != nil}
        if result == .removeSpace && parsed.intent != .removeSpace {return false}
        return !request.needsTarget || options.contains{$0.id == chosen}
    }
    @LocalState private var listing = false
    @LocalState private var started = false
    private var canRun:Bool {result != .unknown && !waiting && valid}
    private func run() {
        guard canRun else {return}
        apply(result,chosen)
    }
    private var available:[TaktIntent] {
        TaktIntent.allCases.filter{$0 != .unknown && !$0.requiresLocalLines && $0 != .removeSpace && $0 != .removeSession}
    }
    @ViewBuilder private var rows:some View {
        if listing {
            ScrollView {
                LazyVStack(alignment:.leading,spacing:4) {
                    ForEach(available,id:\.rawValue) { item in
                        Button {pick(item);listing=false} label:{
                            Text(item.title).padding(5).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }.frame(height:108)
        } else if result != .unknown {
            Label(result.title,systemImage:"checkmark.circle.fill").foregroundStyle(Color.accentColor)
            if request.needsTarget {
                let targets = options
                if targets.isEmpty {
                    Text("一致する対象がありません。名前を確認してください。").font(.caption)
                } else {
                    ScrollView {
                        LazyVStack(alignment:.leading,spacing:3) {
                            ForEach(targets) { item in
                                Button {target=item.id} label:{
                                    HStack {
                                        Image(systemName:chosen == item.id ? "checkmark.circle.fill":"circle")
                                        Text(verbatim:item.label).lineLimit(2).truncationMode(.middle)
                                        Spacer()
                                    }.padding(5).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }.frame(height:targets.count == 1 ? 46:92)
                }
            }
        } else if !suggestions.isEmpty {
            suggestionRows
        } else if !waiting && message.isEmpty {
            Text("近い操作が見つかりません。言い換えるか、一覧から選べます。").font(.caption)
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            rows
            if !message.isEmpty {Text(message).font(.caption).lineLimit(2)}
            HStack {
                Button("閉じる"){classifier.cancel();cancel()}
                if listing || result != .unknown {
                    Button("戻る"){listing=false;pick(.unknown)}
                } else {
                    Button("一覧"){classifier.cancel();listing=true}
                }
                Spacer()
                if waiting {ProgressView().controlSize(.small);Text("Jev").font(.caption)}
                if !listing && result != .unknown {
                    Button("実行",action:run).buttonStyle(.borderedProminent).buttonBorderShape(.capsule).disabled(!canRun)
                }
            }
        }
        .onAppear {
            guard !started else {return}
            started=true
            #if APP_RESTART_TEST
            if let position = RestartFixture.operationPosition {
                guard options.indices.contains(position-1) else {RestartFixture.fail("target position")}
                target = options[position-1].id
            }
            #endif
            if result == .openSession && options.isEmpty && !suggestions.isEmpty {result = .unknown}
            if queryJev && result == .unknown && !input.isEmpty {classify()}
        }
        .onChange(of:confirmTick){_,_ in if !listing {run()}}
        .onChange(of:model){_,_ in resetClassification()}
        .onChange(of:enabled){_,_ in resetClassification()}
        .onDisappear {classifier.cancel()}
    }
}

struct HarnessPreferences: View {
    let rex: Rex
    var remote:RemoteFolder? = nil
    @LocalState private var running: Harness?
    @LocalState var results: [Harness:String] = [:]

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            if let remote {
                Label("Remote · "+remote.label,systemImage:"network").font(.headline)
                Text(verbatim:remote.server+"  /  "+remote.path).font(.caption.monospaced()).textSelection(.enabled)
                Text("Rex で端末とフォルダを照合し、このフォルダで CLI を起動します。通信には接続先の /tmp を使用します。質問は送りません。")
                    .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            } else {
            Label("この Mac  ·  Takt Server",systemImage:"laptopcomputer").font(.headline)
            Text("一時フォルダで CLI を起動し、初期応答と双方向通信を確認します。会話やプロジェクトのファイルは渡しません。")
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            ForEach(Harness.allCases,id:\.self) { agent in
                Divider()
                HStack {
                    Text(agent.rawValue).fontWeight(.medium)
                    Spacer()
                    if running == agent { ProgressView().controlSize(.small) }
                    if running == agent {
                        Button("中止"){running=nil;results[agent]="診断を中止しました。"}
                    } else {
                        Button("接続確認") {
                            results[agent] = nil
                            running = agent
                        }.disabled(running != nil || (remote == nil && agent.executable == nil))
                    }
                }
                if remote == nil {
                Text(agent.executable ?? "CLI が見つかりません")
                    .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if let result = results[agent] {
                    Text(verbatim:result).font(.callout).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                }
            }
            Text("モデルの認証と推論はテストしません。").font(.caption).foregroundStyle(.secondary)
        }.task(id:running) {
            guard let agent = running else {return}
            let report:String
            do {
                if let remote {
                    report = try await rex.diagnoseRemote(agent,folder:remote) { @MainActor status in
                        guard !Task.isCancelled,running == agent else {return}
                        results[agent] = status
                    }
                } else {report = try await rex.diagnoseLocal(agent)}
            } catch {
                report = (results[agent].map{$0+" · 失敗\n"} ?? "") + error.localizedDescription
            }
            guard !Task.isCancelled,running == agent else {return}
            results[agent] = report
            running = nil
        }
    }
}

struct JevPayloadButton:View {
    let model,text:String
    @LocalState private var showing = false
    var body:some View {
        Button("送信内容…"){showing = true}
            .disabled(!JevSample(text:text).valid || model.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            .help("通信せずに Jev の判定リクエストを確認")
            .sheet(isPresented:$showing){JevPayloadPreview(model:model,text:text)}
    }
}

struct JevPayloadPreview:View {
    let model,text:String
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Jev に送る内容").font(.title2.bold())
            Text(verbatim:"POST "+JevClient.classificationURL).font(.callout.monospaced()).textSelection(.enabled)
            Text("この画面では送信しません。API キーは認証ヘッダーに使うため、下の本文には含まれません。").font(.callout)
            if let data = try? JevClient.payload(model:model,text:text) {
                Text(verbatim:"モデル · "+model).lineLimit(2)
                Text("入力文 · "+String(text.count)+" 文字").font(.headline)
                ScrollView {Text(verbatim:text).frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)}
                    .frame(height:60)
                Text("リクエスト本文 · "+data.count.formatted()+" B").font(.headline)
                ScrollView {
                    Text(verbatim:String(decoding:data,as:UTF8.self)).font(.callout.monospaced())
                        .textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                }.padding(10).frame(height:170).background(.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:12))
            } else {Text("本文を作成できませんでした。")}
            HStack {Spacer();Button("閉じる"){dismiss()}.keyboardShortcut(.cancelAction)}
        }.padding(22).frame(width:460)
    }
}
