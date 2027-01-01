import SwiftUI

enum LibraryPrompt:Identifiable {
    case renameRestore(LocalSession,String,String)
    case create(LocalSpace),remove(Library.TrashTarget,String)
    var id:String {
        switch self {
        case .renameRestore(let item,_,_): "restore"+item.id
        case .create(let space): "create"+space.id
        case .remove(let target,_): "remove"+target.id
        }
    }
}

struct LibraryDialog:View {
    let prompt:LibraryPrompt
    let apply:(Library.Action)->Void
    private let initialName:String
    @LocalState private var name:String
    init(prompt:LibraryPrompt,library:Library = Library(),apply:@escaping (Library.Action)->Void) {
        self.prompt = prompt
        self.apply = apply
        switch prompt {
        case .create(let space): initialName = library.nextSessionTitle(in:space.id)
        case .renameRestore(_,let suggestion,_): initialName = suggestion
        case .remove: initialName = ""
        }
        _name = LocalState(initialValue:initialName)
    }
    @LocalState private var recipient:Harness? = nil
    @StateObject private var voice = Dictation()
    @Environment(\.dismiss) private var dismiss
    static func cancelsRemoval(_ result:DictationResult) -> Bool {
        result.issue == nil && ["キャンセル","取り消し","取り消して","やめて"].contains(OperationRequest.clean(result.text))
    }
    static func spokenName(_ result:DictationResult,keeping previous:String) -> String {
        let value = result.text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard result.issue == nil,!value.isEmpty,value.count <= 100 else {return previous}
        return value
    }
    @ViewBuilder private func nameInput(_ placeholder:String,suggestion:String? = nil) -> some View {
        HStack {
            TextField(placeholder,text:$name).disabled(voice.busy)
            Button(voice.recording ? "停止":"音声入力") {
                if voice.recording {voice.finish()} else {voice.requestStart()}
            }.disabled(voice.busy ? !voice.recording : suggestion == nil && !name.isEmpty)
             .keyboardShortcut("d",modifiers:[.command,.shift])
            if let suggestion,name != suggestion,!voice.busy {
                Button("候補に戻す"){name = suggestion}
            } else if suggestion == nil && !name.isEmpty && !voice.busy {
                Button("消去"){name=""}.help("名前を消して録音し直す")
            }
        }
        .background {
            HoldInput(active:voice.busy && !voice.finishing,ready:!voice.busy && (suggestion != nil || name.isEmpty),
                      start:{voice.requestStart()},finish:{
                if voice.recording {voice.finish()} else if !voice.finishing {voice.cancel()}
            },cancel:{if voice.busy {voice.cancel()}})
        }
        if voice.busy && !voice.transcript.isEmpty {Text(verbatim:voice.transcript).lineLimit(2)}
        if !voice.status.isEmpty {Text(voice.status).font(.caption)}
        if voice.finalized && voice.transcript.trimmingCharacters(in:.whitespacesAndNewlines).count > 100 {
            Text("100文字を超えたため名前を変更しませんでした。").font(.caption).foregroundStyle(.orange)
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            switch prompt {
            case .create(let space):
                Text(space.name+" にセッションを追加").font(.headline)
                Text(space.display).font(.caption).foregroundStyle(.secondary)
                nameInput("セッション名",suggestion:initialName)
                Picker("最初の宛先",selection:$recipient) {
                    Text("メモ").tag(nil as Harness?)
                    ForEach(Harness.allCases,id:\.self){agent in Text(agent.rawValue).tag(Optional(agent))}
                }.pickerStyle(.segmented).disabled(voice.busy)
                Text("作成時に Agent は起動しません。宛先は会話ごとに変更できます。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                HStack {
                    ForEach(Array(["1","2","3"].enumerated()),id:\.offset) { i,key in
                        Button(key){recipient = i == 1 ? .codex:i == 2 ? .pi:nil}
                            .keyboardShortcut(KeyEquivalent(Character(key)),modifiers:[.option,.command])
                    }
                }.frame(height:0).opacity(0).accessibilityHidden(true).disabled(voice.busy)
                HStack {
                    Button("キャンセル"){dismiss()}.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("追加"){dismiss();apply(.create(space.id,name,recipient))}.keyboardShortcut(.defaultAction)
                        .disabled(voice.busy || name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || name.count>100)
                }
            case .renameRestore(let item,let suggestion,let destination):
                Text("別の名前で復元").font(.headline)
                Text(destination).font(.caption).foregroundStyle(.secondary)
                Text("「"+item.title+"」と同じ名前のセッションがあります。")
                nameInput("復元後の名前",suggestion:suggestion)
                Text("音声入力で名前を置き換えます。内容を確認してから復元してください。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                HStack {
                    Button("キャンセル"){dismiss()}.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("復元"){dismiss();apply(.restore(item.id,asName:name))}
                        .keyboardShortcut(.defaultAction)
                        .disabled(voice.busy || Library.titleKey(name).isEmpty || name.count > 100 || Library.titleKey(name) == Library.titleKey(item.title))
                }
            case .remove(let target,let title):
                Text("ゴミ箱に移動しますか？").font(.headline)
                Text(title).textSelection(.enabled)
                Text("対象はセッション "+String(target.count)+" 件です。Takt で実行中の作業はありません。実ファイルや外部プロセスには影響しません。左のゴミ箱から復元できます。")
                    .fixedSize(horizontal:false,vertical:true)
                HStack {
                    Button(voice.recording ? "停止":"音声入力") {
                        if voice.recording {voice.finish()} else {voice.requestStart()}
                    }.disabled(voice.busy && !voice.recording)
                     .keyboardShortcut("d",modifiers:[.command,.shift])
                    Text("「キャンセル」で閉じます。音声では削除を確定しません。")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }.background {
                    HoldInput(active:voice.busy && !voice.finishing,ready:!voice.busy,
                              start:{voice.requestStart()},finish:{
                        if voice.recording {voice.finish()} else if !voice.finishing {voice.cancel()}
                    },cancel:{if voice.busy {voice.cancel()}})
                }
                if voice.busy || !voice.finalized {
                    if !voice.status.isEmpty {Text(voice.status).font(.caption)}
                } else {
                    Text("「"+voice.transcript+"」では操作していません。").lineLimit(2).font(.caption)
                }
                HStack {
                    Button("キャンセル"){dismiss()}.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("ゴミ箱に移動",role:.destructive){dismiss();apply(.trash(target))}.disabled(voice.busy)
                }
            }
        }.padding(23).frame(width:395)
        .onChange(of:voice.busy){_,busy in
            guard !busy,voice.finalized else {return}
            switch prompt {
            case .create,.renameRestore:name = Self.spokenName(voice.result,keeping:name)
            case .remove:if Self.cancelsRemoval(voice.result) {dismiss()}
            }
        }
        .onDisappear{voice.cancel()}
    }
}

struct SideTree:View {
    let library:Library
    let size:Double
    let accent:Color
    let choose:()->Void
    let request:(LibraryPrompt)->Void
    let apply:(Library.Action)->Void
    var hosts:[RexHost] = []
    var chooseRemote:(RexHost)->Void = {_ in}
    @LocalState private var hover = ""
    @LocalState private var folded:Set<String> = []
    @LocalState private var showTrash = false

    private func row(_ id:String,_ title:String,_ depth:Int,_ action:@escaping ()->Void) -> some View {
        let selected = library.current?.id == id
        let symbol = depth == 2 ? (selected ? "smallcircle.filled.circle":"circle") :
            (folded.contains(id) ? "chevron.right":"chevron.down")
        return HStack(spacing:0) {
            Button {
                if depth == 2 {apply(.select(id))}
                else if !folded.insert(id).inserted {folded.remove(id)}
            } label:{
                HStack(spacing:6) {
                    Image(systemName:symbol).font(.system(size:size*0.78))
                    Text(title).fontWeight(depth==2 ? .regular:.semibold).lineLimit(2).truncationMode(.middle).help(title)
                    Spacer(minLength:0)
                }.frame(minHeight:32).contentShape(Rectangle())
            }
            Button(action:action) {
                Image(systemName:depth==2 ? "xmark":"plus.circle")
                    .font(.system(size:size*0.8)).frame(width:26,height:30).contentShape(Rectangle())
            }.accessibilityLabel(depth==2 ? "セッションを削除":depth==1 ? "セッション追加":"ワークスペース追加")
             .opacity(hover==id ? 1:0).allowsHitTesting(hover==id)
        }.padding(.leading,6).foregroundStyle(selected ? accent : .primary)
         .background{if selected {Color.clear.lens(10)}}
         .padding(.leading,CGFloat(depth)*13).contentShape(Rectangle())
         .onHover { inside in if inside {hover=id} else if hover==id {hover=""} }
    }

    private var machines:[RexHost] {
        var result = hosts
        for space in library.spaces {
            if let r = space.remote,!result.contains(where:{$0.id == r.registration}) {
                result.append(RexHost(id:r.registration,label:r.label))
            }
        }
        return result
    }
    private func folders(_ host:String?) -> some View {
                ForEach(library.spaces.filter{!$0.deleted && $0.remote?.registration == host}) { space in
                    let sessions = library.children(space.id)
                    row(space.id,space.name,1){request(.create(space))}
                        .help(space.display)
                        .contextMenu {
                            Button("セッション追加"){request(.create(space))}
                            Button("ワークスペースを削除",role:.destructive){request(.remove(.workspace(space.id,sessions),space.display))}
                        }
                    if !folded.contains(space.id) {
                        let labels = library.sessionLabels(space.id)
                        ForEach(sessions) { item in
                            let label = labels[item.id] ?? item.title
                            row(item.id,label,2){request(.remove(.session(item),space.display+" / "+label))}.id(item.id)
                                .contextMenu {
                                    Button("セッションを削除",role:.destructive){request(.remove(.session(item),space.display+" / "+label))}
                                }
                        }
                    }
                }
    }

    var body:some View {
        VStack(alignment:.leading,spacing:3) {
            row("mac","この Mac",0,choose).contextMenu{Button("ワークスペース追加",action:choose)}
            if !folded.contains("mac") {
                folders(nil)
            }
            ForEach(machines){host in
                row("remote"+host.id,"Remote · "+host.label,0){chooseRemote(host)}
                    .contextMenu{Button("ワークスペース追加"){chooseRemote(host)}}
                if !folded.contains("remote"+host.id) {folders(host.id)}
            }
            let deleted = library.spaces.filter(\.deleted)
            let hidden = Set(deleted.map(\.id))
            let removed = library.sessions.filter{$0.deleted && !hidden.contains($0.space)}
            if !deleted.isEmpty || !removed.isEmpty {
                DisclosureGroup("ゴミ箱",isExpanded:$showTrash) {
                    ForEach(deleted) { space in
                        Button("復元 · "+space.name){apply(.restore(space.id))}.help(space.path)
                    }
                    ForEach(removed) { item in
                        let destination = library.spaces.first{$0.id == item.space}?.display ?? item.path
                        Button("復元 · "+item.title){
                            if let suggestion = library.restoreSuggestion(item) {
                                request(.renameRestore(item,suggestion,destination))
                            } else {apply(.restore(item.id))}
                        }.help(destination)
                    }
                }.font(.callout).padding(6)
            }
        }.onChange(of:library.current?.id) {_,_ in
            guard let current = library.current else {return}
            folded.remove(current.space)
            folded.remove(library.remote.map{"remote"+$0.registration} ?? "mac")
        }.buttonStyle(.plain)
    }
}
