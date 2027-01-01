import SwiftUI

struct Comparison: View {
    let rows: [PatchRow]
    let size: Double
    let accent: Color
    let path:String
    let cite:(String)->Void
    @Binding var selection:PatchSelection?
    var pin:((String)->Void)? = nil
    var navigationRevision = 0
    var reviewing = false
    @LocalState private var extending = false
    private func cell(_ line: PatchRow.Line?, _ changed: Bool, _ color: Color, _ index:Int, right:Bool) -> some View {
        let selected = selection?.right == right && selection?.range.contains(index) == true && line != nil
        return HStack(alignment:.top,spacing:10) {
            if reviewing {
                Text(line.map { String($0.number) } ?? "")
                    .foregroundStyle(.secondary).frame(minWidth:size*3,alignment:.trailing)
            } else {
            Button {
                selection = .clicked(index,right:right,extending:extending || NSEvent.modifierFlags.contains(.shift),from:selection)
                extending = false
            } label: {
                Text(line.map { String($0.number) } ?? "")
                    .foregroundStyle(selected ? accent : Color.secondary)
                    .frame(minWidth:size*4,alignment:.trailing).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(line == nil).help("行を選択 · Shift で範囲選択")
            }
            Text(verbatim:line?.text ?? "").textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:0)
        }.padding(.vertical,4).padding(.trailing,6)
         .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
         .background(selected ? accent.opacity(0.25) : changed && line != nil ? color.opacity(0.15) : .clear)
    }
    var body: some View {
        VStack {
            if !reviewing {
            HStack {
                if let selection {
                    if let quote = selection.excerpt(path:path,rows:rows) {
                        Text(quote.components(separatedBy:"\n")[0]).help(quote).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("変更前後を引用"){cite(quote)}.keyboardShortcut("e",modifiers:[.command,.shift])
                        if let pin {
                            Button {pin(quote)} label: {Image(systemName:"pin")}
                                .accessibilityLabel("変更前後を固定引用")
                                .help("変更前後を固定引用（⌃⌘E）")
                        }
                    } else {Text("省略された行をまたがずに選択してください。")}
                    Button(extending ? "終了行を選択中" : "範囲を広げる"){extending.toggle()}
                        .help("同じ側の終了行をクリックして範囲を選択")
                    Button("解除"){self.selection = nil;extending = false}
                } else {Text("行番号をクリック → 「範囲を広げる」で終了行を指定 · Shift＋クリックも使用可能").foregroundStyle(.secondary)}
            }.frame(height:28)
            }
            HStack {
                Text(reviewing ? "変更前" : "HEAD").frame(maxWidth:.infinity)
                Text(reviewing ? "変更案" : "作業ツリー").frame(maxWidth:.infinity)
            }.fontWeight(.medium)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(rows.indices,id:\.self) { i in
                            let row = rows[i]
                            if let header = row.header {
                                Text(verbatim:header).foregroundStyle(accent).padding(8)
                                    .frame(maxWidth:.infinity,alignment:.leading).background(accent.opacity(0.08))
                            } else {
                                HStack(alignment:.top,spacing:0) {
                                    cell(row.left,row.changed,.red,i,right:false)
                                    Divider()
                                    cell(row.right,row.changed,.mint,i,right:true)
                                }.fixedSize(horizontal:false,vertical:true).id(i)
                            }
                        }
                    }.font(.system(size:size,design:.monospaced))
                }.onAppear {
                    if let selection {proxy.scrollTo(selection.anchor,anchor:.center)}
                }.onChange(of:navigationRevision) {_,_ in
                    extending = false
                    if let selection {proxy.scrollTo(selection.end,anchor:.center)}
                }
            }
        }.padding()
    }
}

struct ChangeList:View {
    let files:[GitChange]
    let selected:String
    let accent:Color
    let message:String
    var picking:FileReferences? = nil
    let open:(String)->Void
    var body:some View {
        FollowingScroll(selection:selected) {
            LazyVStack(alignment:.leading,spacing:4) {
                if files.isEmpty {
                    Text(message.isEmpty ? "表示する変更なし":message).font(.callout).foregroundStyle(.secondary)
                }
                ForEach(files) {file in
                    Button {open(file.path)} label:{
                        HStack(spacing:6) {
                            if let picking {
                                Image(systemName:picking.contains(file.path) ? "checkmark.circle.fill":"circle")
                                    .foregroundStyle(accent)
                            }
                            Text(file.removed ? "−" : file.status.contains("A") ? "+" : file.status=="??" ? "?" : "M")
                                .font(.caption.monospaced().bold())
                                .foregroundStyle(file.removed ? Color.red : file.label=="変更" ? accent : Color.green)
                                .frame(width:15)
                            VStack(alignment:.leading,spacing:2) {
                                Text(verbatim:(file.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                                if let stage = file.stageLabel {
                                    Text(stage).font(.caption).foregroundStyle(accent)
                                }
                                let parent = (file.path as NSString).deletingLastPathComponent
                                Text(verbatim:file.label+(parent.isEmpty ? "":" · "+parent))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                        }.padding(6).frame(maxWidth:.infinity,alignment:.leading)
                         .background(selected == file.path ? accent.opacity(0.16):Color.clear,in:RoundedRectangle(cornerRadius:8))
                         .contentShape(Rectangle())
                    }.buttonStyle(.plain).help(file.path).id(file.path)
                }
            }
        }
    }
}

struct FileReferencePanel:View {
    @Binding var files:FileReferences
    let load:(FileReferences,FileQuoteMode) async throws -> [ContextTray.Item]
    let apply:([ContextTray.Item])->Void
    init(files:Binding<FileReferences>,initialMode:FileQuoteMode = .paths,
         load:@escaping (FileReferences,FileQuoteMode) async throws -> [ContextTray.Item],
         apply:@escaping ([ContextTray.Item])->Void) {
        _files = files
        _mode = LocalState(initialValue:initialMode)
        _loading = LocalState(initialValue:initialMode != .paths)
        self.load = load
        self.apply = apply
    }
    @LocalState private var mode:FileQuoteMode
    #if RENDER_TEST
    var displayed:([ContextTray.Item])->Void = {_ in}
    #endif
    @LocalState private var preview:[ContextTray.Item] = []
    @LocalState private var loading:Bool
    @LocalState private var problem = ""
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Label("ファイルを引用 · \(files.paths.count)件",systemImage:"doc.on.doc").font(.headline)
            Picker("引用形式",selection:$mode) {
                ForEach(FileQuoteMode.allCases,id:\.self){Text($0.rawValue).tag($0)}
            }.pickerStyle(.segmented).disabled(loading)
            Text(mode == .paths ? "ファイル名と相対パスだけを追加します。" : "最大10件・合計80 KB。機密情報がないか確認してください。送信は会話欄から行います。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if !problem.isEmpty {Text(problem).foregroundStyle(.orange).font(.callout)}
            if loading {
                ProgressView("Takt Server から取得中…").frame(maxWidth:.infinity,maxHeight:.infinity)
            } else if !preview.isEmpty {
                ScrollView {
                    VStack(alignment:.leading,spacing:12) {
                        ForEach(preview.indices,id:\.self){ index in
                            Text(verbatim:preview[index].text).font(.system(.callout,design:.monospaced))
                                .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                            Divider()
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                    #if RENDER_TEST
                    .onAppear {displayed(preview)}
                    .onDisappear {displayed([])}
                    #endif
                }
            } else {
                ScrollView {
                    VStack(spacing:6) {
                        ForEach(Array(files.paths.enumerated()),id:\.offset){_,path in
                            HStack {
                                Text(verbatim:path).font(.body.monospaced()).fixedSize(horizontal:false,vertical:true)
                                Spacer()
                                Button("外す",systemImage:"xmark"){try? files.toggle(path)}
                                    .labelStyle(.iconOnly).buttonStyle(.plain).help("選択から外す")
                            }.padding(10).background(.primary.opacity(0.06),in:RoundedRectangle(cornerRadius:10))
                        }
                    }
                }
            }
            HStack {
                Button(loading ? "中止" : "選択に戻る"){loading=false;dismiss()}.keyboardShortcut(.cancelAction)
                Spacer()
                if !preview.isEmpty {Button("一覧に戻る"){preview=[]}}
                Button(mode != .paths && preview.isEmpty ? "内容を確認" : "引用に追加"){
                    if mode == .paths {
                        if let item = files.item {apply([item]);dismiss()}
                    } else if preview.isEmpty {
                        problem = ""
                        loading = true
                    } else {apply(preview);dismiss()}
                }.disabled(files.paths.isEmpty || loading).keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width:480,height:410)
        .onChange(of:mode){_,_ in preview=[];problem=""}
        .onChange(of:files){_,_ in loading=false;preview=[];problem=""}
        .task(id:loading) {
            guard loading else {return}
            do {
                let items = try await load(files,mode)
                guard !Task.isCancelled else {return}
                preview = items
            } catch {
                guard !Task.isCancelled else {return}
                problem = error.localizedDescription
            }
            loading = false
        }
    }
}
