import SwiftUI

struct VisualAnswer: View {
    let reply:VisualReply
    let size:Double
    let codeSize:Double
    let accent:Color
    let open:(Artifact)->Void
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            if !reply.text.isEmpty {
                ReplyMarkdown(blocks:ReplyBlock.parse(reply.text),size:size+1,codeSize:codeSize)
            }
            ForEach(reply.items,id:\.id){item in
                Button {open(item)} label:{
                    HStack {
                        Image(systemName:item.page == 2 ? "point.3.connected.trianglepath.dotted":"macwindow")
                        VStack(alignment:.leading){
                            Text(item.page == 2 ? "図解を開く":"プレビューを開く").fontWeight(.medium)
                            Text(verbatim:item.title).font(.caption).lineLimit(2)
                        }
                        Spacer()
                        Image(systemName:"arrow.up.right")
                    }.padding(12).foregroundStyle(accent).background(accent.opacity(0.13),in:RoundedRectangle(cornerRadius:14))
                }.buttonStyle(.plain)
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}

private extension PreviewTint {
    func color(_ accent:Color)->Color {
        guard self != .app,let rgb = Int(rawValue.dropFirst(),radix:16) else {return accent}
        return Color(rgb:rgb)
    }
}

struct VisualPanel:View {
    let item:Artifact
    let accent:Color
    let visit:(Artifact.Destination)->Void
    @LocalState private var focus = ""
    @LocalState private var outline = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var flowTop
    @LocalState private var radius = 14.0
    @LocalState private var tint:PreviewTint = .app
    @LocalState private var comment = ""
    @LocalState private var commentSheet = false
    var version:VisualVersion? = nil
    var cite:((ContextTray.Item)->Void)? = nil
    var point:((DiagramPointer?)->Void)? = nil
    var previewPoint:((PreviewPointer?)->Void)? = nil
    let feedback:(String,String)->Void
    var body:some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    Text(verbatim:item.title).font(.title3.bold())
                    HStack {
                        Text(item.page == 2 ? "図解":"静的プレビュー").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if let version,let cite {
                            Menu("要素を引用",systemImage:"quote.bubble") {
                                ForEach(item.content.nodes){node in
                                    Button {
                                        if let quote = item.quoteNode(node.id,message:version.message) {cite(quote)}
                                    } label:{Text(verbatim:node.id+" · "+String(node.label.prefix(48)))}
                                }
                            }.fixedSize()
                        }
                    }
                    if item.actions != nil {
                        ForEach((item.actions ?? []).indices,id:\.self) { index in
                            if let action = item.actions?[index],let link = item.destination(action) {
                                Button {visit(link)} label:{
                                    VStack(alignment:.leading,spacing:3) {
                                        Text(verbatim:action.label).fontWeight(.medium)
                                        Text(verbatim:link.title).font(.caption).foregroundStyle(.secondary)
                                    }.frame(maxWidth:.infinity,alignment:.leading).padding(9)
                                        .background(accent.opacity(0.12),in:RoundedRectangle(cornerRadius:10))
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    if item.page == 2 {
                        Picker("図解の表示",selection:$outline) {
                            Text("流れ").tag(false)
                            Text("一覧").tag(true)
                        }.pickerStyle(.segmented).labelsHidden().id(flowTop)
                        if !outline {
                            if point != nil {
                                Label("「ここを説明して」で前後の処理を引用",systemImage:"waveform")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            DiagramFlow(item:item,accent:accent,focus:$focus,visit:visit,choose:{ id in
                                withAnimation(reduceMotion ? nil:.easeInOut(duration:0.18)) {
                                    focus = id
                                    proxy.scrollTo(flowTop,anchor:.top)
                                }
                            },message:version?.message,cite:cite)
                        } else {
                        ForEach(item.content.nodes){node in
                            VStack(alignment:.leading,spacing:6) {
                                Text(verbatim:node.label).fontWeight(.medium).textSelection(.enabled)
                                if let link = node.sourceLink {
                                    Button {visit(link)} label:{
                                        Label(link.title,systemImage:"doc.text")
                                    }.font(.caption.monospaced()).buttonStyle(.plain).foregroundStyle(accent)
                                }
                            }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
                             .background(accent.opacity(focus == node.id ? 0.28 : 0.1),in:RoundedRectangle(cornerRadius:14)).id(node.id)
                            let links = item.content.edges.filter{$0.from == node.id}
                            ForEach(links.indices,id:\.self){i in
                                let edge = links[i]
                                let destination = item.content.nodes.first{$0.id == edge.to}
                                Button {
                                    focus = edge.to
                                    withAnimation(reduceMotion ? nil:.default) {proxy.scrollTo(edge.to,anchor:.center)}
                                } label:{
                                    HStack {
                                        Image(systemName:"arrow.turn.down.right")
                                        if let label = edge.label {Text(verbatim:label).foregroundStyle(.secondary)}
                                        Text(verbatim:destination?.label ?? "").lineLimit(2)
                                    }
                                }.buttonStyle(.plain).foregroundStyle(accent).padding(.leading,16)
                            }
                        }
                        }
                    } else {
                        PreviewCanvas(item:item,accent:tint.color(accent),radius:radius,message:version?.message,cite:cite,tint:tint,point:previewPoint)
                        HStack(spacing:8) {
                            Text("配色").font(.callout)
                            ForEach(PreviewTint.allCases,id:\.self) { choice in
                                Button {tint = choice} label:{
                                    Circle().fill(choice.color(accent)).frame(width:20,height:20)
                                        .overlay {
                                            if choice == .app {Image(systemName:"wand.and.stars").font(.caption2).foregroundStyle(.white)}
                                        }.padding(3)
                                        .overlay(Circle().stroke(tint == choice ? Color.primary : Color.clear,lineWidth:1.5))
                                }.buttonStyle(.plain).help(choice.label).accessibilityLabel(choice.label)
                                    .accessibilityAddTraits(choice == tint ? .isSelected : [])
                            }
                            Spacer(minLength:0)
                            Button {
                                tint = item.previewTint ?? .app
                                radius = Double(item.previewRadius ?? 14)
                            } label:{Image(systemName:"arrow.uturn.backward")}
                                .buttonStyle(.plain).help("生成時の配色と角丸に戻す")
                        }
                        Slider(value:$radius,in:0...30,step:1){Text("角丸 "+String(Int(radius)))}
                    }
                    HStack {
                        TextField("修正したいところ",text:$comment,axis:.vertical).lineLimit(1...5)
                        BranchDictation(purpose:.visualComment,draft:$comment)
                        if version != nil {
                            Button {commentSheet = true} label:{Image(systemName:"text.bubble")}
                                .keyboardShortcut("y",modifiers:[.control,.command])
                                .help("録音キーで修正コメントを入力 ⌃⌘Y")
                                .accessibilityLabel("修正コメントを開く")
                                .sheet(isPresented:$commentSheet) {
                                    VisualCommentSheet(title:item.title,comment:$comment)
                                }
                        }
                    }
                    if comment.utf8.count > 16000 {
                        Text("16 KBを超えたため保存できません。コメントを短くしてください。").foregroundStyle(.orange).font(.caption)
                    }
                    if let version {
                        EvaluationPanel(item:item,version:version,comment:$comment,radius:$radius,tint:$tint,revise:feedback)
                    }
                }.padding(10)
            }
        }
        .onAppear {
            if version == nil {tint = item.previewTint ?? .app;radius = Double(item.previewRadius ?? 14)}
        }
        .onChange(of:outline ? nil:focus,initial:true) { _,value in
            guard item.page == 2,let version,let point else {return}
            point(value.flatMap{DiagramPointer(item,message:version.message,focus:$0)})
        }
    }
}


struct RegionHighlight:View {
    let region:PreviewRegion
    let accent:Color
    var body:some View {
        let rect = region.rect
        RoundedRectangle(cornerRadius:4)
            .fill(accent.opacity(0.17))
            .overlay(RoundedRectangle(cornerRadius:4).strokeBorder(accent,lineWidth:1.5))
            .frame(width:rect.width,height:rect.height)
            .position(x:rect.midX,y:rect.midY).allowsHitTesting(false)
    }
}

struct PreviewCanvas:View {
    let item:Artifact
    let accent:Color
    let radius:Double
    let message:String?
    let cite:((ContextTray.Item)->Void)?
    var tint:PreviewTint = .app
    var point:((PreviewPointer?)->Void)? = nil
    @Namespace private var space
    @LocalState private var frames:[String:CGRect] = [:]
    @LocalState private var region:PreviewRegion?
    @LocalState private var selecting = false
    @GestureState private var dragging = false
    private var pointer:PreviewPointer? {
        guard !dragging,selecting,let region,let message,
              let quote = region.quote(item,message:message,frames:frames,radius:radius,tint:tint) else {return nil}
        return PreviewPointer(version:.init(message:message,artifact:item.id),quote:quote)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            if cite != nil,message != nil {
                Button(selecting ? "範囲選択を終了":"範囲を選択",systemImage:"rectangle.dashed"){
                    selecting.toggle()
                    region = nil
                }.buttonStyle(.plain).foregroundStyle(accent)
            }
            VStack(alignment:.leading,spacing:15) {
                ForEach(item.content.nodes){node in
                    Group {
                        switch node.style {
                        case "heading": Text(verbatim:node.label).font(.title2.bold())
                        case "button": Text(verbatim:node.label).fontWeight(.semibold).padding(12).frame(maxWidth:.infinity).background(accent.opacity(0.23),in:RoundedRectangle(cornerRadius:radius))
                        case "field": Text(verbatim:node.label).foregroundStyle(.secondary).padding(12).frame(maxWidth:.infinity,alignment:.leading).overlay(RoundedRectangle(cornerRadius:radius).stroke(.secondary.opacity(0.4)))
                        default: Text(verbatim:node.label)
                        }
                    }.onGeometryChange(for:CGRect.self) {[space] proxy in
                        proxy.frame(in:.named(space))
                    } action:{frame in
                        frames[node.id] = frame
                        region = nil
                    }
                }
            }.padding(20).frame(maxWidth:.infinity,alignment:.leading).lens(radius)
            .coordinateSpace(name:space)
            .overlay {
                if selecting {
                    GeometryReader {proxy in
                        Color.clear.contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance:1).updating($dragging){_,state,_ in state = true}.onChanged {value in
                                region = PreviewRegion(value.startLocation,value.location,size:proxy.size)
                            })
                        if let region {RegionHighlight(region:region,accent:accent)}
                    }.onGeometryChange(for:CGSize.self){$0.size} action:{_ in region = nil}
                }
            }
            if selecting {
                if let region,let message,let cite,
                   let quote = region.quote(item,message:message,frames:frames,radius:radius,tint:tint) {
                    let nodes = region.nodes(item,frames:frames)
                    if point != nil {
                        Label("「この範囲を直して」で引用",systemImage:"waveform").font(.caption).foregroundStyle(.secondary)
                    }
                    Text(verbatim:nodes.isEmpty ? "余白（要素なし）":nodes.map{$0.label}.joined(separator:" · "))
                        .font(.callout).lineLimit(3).help(quote.text)
                    HStack {
                        Button("解除"){self.region = nil}
                        Spacer()
                        Button("範囲を引用"){cite(quote);self.region = nil;selecting = false}
                    }
                } else {
                    Text("プレビュー内をドラッグしてください。").font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of:pointer,initial:true){_,value in point?(value)}
        .onDisappear {point?(nil)}
    }
}

struct VisualHistoryBar:View {
    let history:VisualHistory
    let current:VisualHistory.Entry.Key
    let open:(VisualHistory.Entry)->Void
    var body:some View {
        if let position = history.index(current) {
            HStack(spacing:10) {
                Button {
                    if let entry = history.neighbor(current,offset:-1) {open(entry)}
                } label:{Image(systemName:"chevron.left")}
                .disabled(position == 0).help("前の成果物")
                Menu {
                    ForEach(history.entries.indices.reversed(),id:\.self){i in
                        let entry = history.entries[i]
                        Button {
                            open(entry)
                        } label:{
                            Text(verbatim:(i == position ? "✓ " : "")+String(i+1)+" · "+entry.agent+" · "+entry.item.title)
                        }
                    }
                } label:{
                    Text("履歴 \(position+1)/\(history.entries.count) · "+history.entries[position].agent)
                        .monospacedDigit().lineLimit(1)
                }.frame(maxWidth:.infinity)
                Button {
                    if let entry = history.neighbor(current,offset:1) {open(entry)}
                } label:{Image(systemName:"chevron.right")}
                .disabled(position+1 == history.entries.count).help("次の成果物")
            }.padding(.horizontal,10)
        }
    }
}

struct VisualCommentSheet:View {
    let title:String
    @Binding var comment:String
    @Environment(\.dismiss) private var dismiss
    @AppStorage(HoldKey.preference) private var key = 0
    @AppStorage(HoldKey.togglePreference) private var toggle = false

    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Label("修正コメント",systemImage:"text.bubble").font(.headline)
            Text(verbatim:title).lineLimit(2)
            Group {
                if HoldKey.keys[key] != nil {
                    Text("F"+String(key)+(toggle ? " で録音開始・停止":" を押している間だけ録音"))
                } else {
                    Text("「音声入力」で録音します。録音キーは音声設定で選べます。")
                }
            }.font(.callout).foregroundStyle(.secondary)
            ScrollView {
                Text(verbatim:comment.isEmpty ? "まだコメントはありません":comment)
                    .textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
            }.padding(10).frame(height:108).background(.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:10))
            Text("反映したコメントはこの Mac に保存されます。Agent には送信しません。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                BranchDictation(purpose:.visualComment,draft:$comment)
                Spacer()
                Button("閉じる"){dismiss()}.keyboardShortcut(.cancelAction)
            }
        }.padding(20).frame(width:440)
            .modifier(BranchRecordingKey(purpose:.visualComment,draft:$comment))
            #if APP_RESTART_TEST
            .background(CommentSheetProbe(title:title,comment:comment))
            #endif
    }
}
