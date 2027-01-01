import SwiftUI
import AppKit

struct TerminalHistory:View {
    let records:[RunRecord]
    var reveal:((String)->Void)? = nil
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Label("この分岐の実行履歴",systemImage:"clock.arrow.circlepath").font(.headline)
            Text("コマンド記録がある直近20回。各回最大20件で、コマンド本文と出力は保存しません。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:12) {
                    ForEach(records) { run in
                        VStack(alignment:.leading,spacing:5) {
                            HStack {
                                Text(run.agent).bold()
                                Text(run.label).foregroundStyle(.secondary)
                                Spacer()
                                Button("依頼へ移動"){reveal?(run.id)}.disabled(reveal == nil)
                                    .accessibilityLabel("この実行の依頼へ移動")
                            }
                            Text(verbatim:run.started+" UTC").font(.caption).foregroundStyle(.secondary)
                            Text(run.commandSummary).foregroundStyle(run.needsCommandReview ? Color.orange:Color.green)
                            ForEach(run.commands.indices,id:\.self) { i in
                                let item = run.commands[i]
                                Text(verbatim:String(i+1)+"  "+item.label)
                                    .font(.system(.caption,design:.monospaced))
                                    .foregroundStyle(item.status == .failed ? Color.red:Color.primary)
                            }
                            Divider()
                        }.textSelection(.enabled)
                    }
                }
            }.frame(maxHeight:290).fixedSize(horizontal:false,vertical:true)
        }.padding(16).frame(width:330)
    }
}

struct TerminalPanel:View {
    let log:ExecutionLog
    let size:Double
    let accent:Color
    let active:Bool
    var connection:Snapshot? = nil
    var folder:RemoteFolder? = nil
    var rex:Rex? = nil
    var shellRoot:URL? = nil
    var shellSession:String = ""
    #if TAKT_GHOSTTY
    @LocalState private var shell:ShellTarget?
    #endif
    @LocalState private var choosing = false
    @LocalState private var showJobs = false
    var records:[RunRecord] = []
    var reveal:((String)->Void)? = nil
    @LocalState private var showingHistory = false
    var runID = ""
    var selected:(String?)->Void = {_ in}
    @AppStorage("terminal.expanded") private var expanded = true
    @Binding var pinned:String?
    var navigate:(TaktIntent)->Void = {_ in}
    let cite:(String)->Void
    @LocalState private var selection:TextSelection?
    @LocalState private var selectedID:String?
    @LocalState private var failure = ""
    private var entry:ExecutionLog.Entry? {
        log.entries.first{$0.id == pinned} ?? log.latest
    }
    private var ink:Color {
        switch entry?.status {
        case .running:accent
        case .success:.green
        case .failed:.red
        case .declined,.unknown:.orange
        case nil:.secondary
        }
    }
    private var excerpt:String? {
        guard let entry,selectedID == entry.id,entry.status != .running,case .selection(let range) = selection?.indices,
              !range.isEmpty,range.upperBound <= entry.output.endIndex else {return nil}
        return entry.excerpt(runID:runID,range:range)
    }
    private func showJob(_ id:String?) {
        selection = nil
        pinned = id
        expanded = true
        showJobs = false
    }
    private var jobList:some View {
        let running = log.entries.reversed().filter{$0.status == .running}
        let jobs:[ExecutionLog.Entry] = log.problems + running
        return VStack(alignment:.leading,spacing:10) {
            Button("最新の実行を追う"){showJob(nil)}
            ScrollView {
                VStack(alignment:.leading,spacing:10) {
                    ForEach(jobs) { event in
                        Button {
                            showJob(event.id)
                        } label:{
                            VStack(alignment:.leading,spacing:3) {
                                Text(event.summary).foregroundStyle(event.status == .running ? accent : .orange)
                                Text(verbatim:event.command).monospaced().lineLimit(2)
                            }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }.frame(maxHeight:280).fixedSize(horizontal:false,vertical:true)
        }.padding(14).frame(width:310)
    }
    private var jobButton:some View {
        let running = log.runningCount
        let alerts = log.problems.count
        let title = "実行中 \(running) 件、失敗・拒否・状態不明 \(alerts) 件"
        return Button {showJobs = true} label:{
            HStack(spacing:5) {
                if running > 0 {
                    Label(String(running),systemImage:"play.fill").foregroundStyle(accent)
                }
                if alerts > 0 {
                    Label(String(alerts),systemImage:"exclamationmark.triangle.fill").foregroundStyle(Color.orange)
                }
                Image(systemName:"chevron.down").foregroundStyle(.secondary)
            }.font(.caption).monospacedDigit().fixedSize()
        }.buttonStyle(.plain)
        .accessibilityLabel(title)
        .popover(isPresented:$showJobs) {jobList}
        .help("実行中と要確認のコマンドを表示")
    }
    var body:some View {
        VStack(alignment:.leading,spacing:8){
            HStack(spacing:7){
                Button {withAnimation(.easeInOut(duration:0.15)){expanded.toggle()}} label:{
                    HStack(spacing:7) {
                        Image(systemName:expanded ? "chevron.down":"chevron.right").font(.caption)
                        let summary = log.terminalSummary(entry,active:active)
                        let status = Text(summary).font(.caption.monospaced()).foregroundStyle(ink)
                        ViewThatFits(in:.horizontal) {
                            HStack(spacing:7) {Text("Terminal").monospaced();status}.fixedSize()
                            status.fixedSize()
                            status.fixedSize(horizontal:false,vertical:true)
                        }.help("Terminal · "+summary)
                        Spacer(minLength:0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                if log.entries.count > 1 && (!log.problems.isEmpty || log.runningCount > 0) {
                    jobButton
                }
                if !records.isEmpty {
                    Button {showingHistory=true} label:{Image(systemName:"clock.arrow.circlepath")}
                        .buttonStyle(.plain).help("この分岐の実行履歴").accessibilityLabel("この分岐の実行履歴")
                        .popover(isPresented:$showingHistory){
                            TerminalHistory(records:records,reveal:reveal.map { action in
                                { id in showingHistory=false;action(id) }
                            })
                        }
                }
                #if TAKT_GHOSTTY
                if let shellRoot,folder==nil,connection != nil,!shellSession.isEmpty {
                    Button {shell=ShellTarget(root:shellRoot,session:shellSession)} label:{Image(systemName:"terminal")}
                        .buttonStyle(.plain).help("シェルを開く").accessibilityLabel("シェルを開く")
                        .sheet(item:$shell){target in ShellView(target:target,size:size)}
                }
                #endif
                if pinned != nil {
                    Button {showJob(nil)} label:{Image(systemName:"pin.fill").foregroundStyle(accent)}
                        .buttonStyle(.plain).help("固定表示を解除して最新の実行を追う（⌃⌘L）")
                        .accessibilityLabel("最新の実行を追う")
                }
            }
            if expanded,!active,log.entries.isEmpty,let last = records.first {
                Button {showingHistory=true} label:{
                    Label("前回の記録 · "+last.commandSummary,systemImage:"clock")
                        .font(.caption).foregroundStyle(last.needsCommandReview ? Color.orange:Color.secondary)
                        .fixedSize(horizontal:false,vertical:true)
                }.buttonStyle(.plain)
            }
            if !failure.isEmpty {Text(failure).font(.caption)}
            if expanded,let usage = log.usage {
                Text(usage.label).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            if expanded,let entry {
                HStack {
                    Menu {
                        Button("最新の実行を追う"){selection=nil;pinned=nil}
                        ForEach(log.entries.reversed()){event in
                            Button(event.status.rawValue+" · "+String(event.command.prefix(55))){selection=nil;pinned=event.id}
                        }
                    } label:{
                        Text(verbatim:"$ "+entry.command).lineLimit(1).truncationMode(.middle).monospaced()
                    }.menuStyle(.borderlessButton).help(entry.command)
                    Button("引用"){if let excerpt {cite(excerpt)}}.disabled(excerpt == nil || active)
                }
                if entry.status == .running {
                    ScrollView([.vertical,.horizontal]) {
                        Text(verbatim:entry.output).font(.system(size:size,design:.monospaced)).fixedSize()
                    }.defaultScrollAnchor(.bottomLeading).frame(maxWidth:.infinity,alignment:.leading).frame(height:80)
                } else {
                    SourceReader(text:entry.output,diff:false,size:size,accent:accent,selection:Binding(
                            get:{selectedID == entry.id ? selection : nil},
                            set:{selectedID = entry.id; selection = $0}))
                        .id(entry.id).frame(height:80)
                }
            }
        }.padding(11).background(.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:16))
         .background {
             Group {
                 Button("前のコマンドを表示"){navigate(.priorJob)}.keyboardShortcut("[",modifiers:[.control,.command])
                 Button("次のコマンドを表示"){navigate(.nextJob)}.keyboardShortcut("]",modifiers:[.control,.command])
                 Button("失敗したコマンドを表示"){navigate(.failedJob)}.keyboardShortcut("f",modifiers:[.control,.option,.command])
                 Button("最新の実行を追う"){navigate(.followJob)}.keyboardShortcut("l",modifiers:[.control,.command])
             }.opacity(0).allowsHitTesting(false).accessibilityHidden(true)
         }
         .onChange(of:log.entries.map(\.id)) {_,ids in
             if let pinned,!ids.contains(pinned) {self.pinned=nil;selection=nil}
         }
         .onChange(of:entry?.id){_,_ in selection=nil}
         .onChange(of:runID){_,_ in selection=nil;selectedID=nil;pinned=nil}
         .onChange(of:expanded && !active ? excerpt:nil){_,value in selected(value)}
         .onDisappear {selected(nil)}
    }
}

struct TerminalChooser:View {
    let rex:Rex
    let snapshot:Snapshot
    let folder:RemoteFolder?
    @Environment(\.dismiss) private var dismiss
    @LocalState private var route:TerminalRoute?
    @LocalState private var selected:TerminalRoute.Client?
    @LocalState private var focusPane = false
    @LocalState private var message = ""
    @LocalState private var busy = false
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Rex の接続端末を選択").font(.title2.bold())
            Text(verbatim:folder.map{"Remote · "+$0.label} ?? "この Mac")
            Text("表示先のアプリを選ぶと、Takt の接続端末があるタブを開きます。Agent の実行ログは Takt に残ります。")
                .font(.callout).foregroundStyle(.secondary)
            if let route {
                Text(verbatim:route.title).lineLimit(2)
                Text("端末 ID · "+String(route.block.suffix(10))).font(.caption.monospaced())
                Toggle("タブ内の接続ペインにもフォーカス",isOn:$focusPane).disabled(busy)
                if focusPane {
                    Text("共有セッションでは他の画面のフォーカスも変わります。").font(.caption).foregroundStyle(.orange)
                }
                ScrollView {
                    VStack(alignment:.leading) {
                        ForEach(route.clients) {client in
                            Button {
                                selected = client
                            } label:{
                                HStack {
                                    Image(systemName:"macwindow")
                                    Text(verbatim:client.label).lineLimit(1)
                                    Spacer()
                                    Text(verbatim:String(client.id.suffix(10))).font(.caption.monospaced())
                                }.padding(10).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(height:min(164,CGFloat(route.clients.count)*46)).disabled(busy)
            } else if message.isEmpty {ProgressView().controlSize(.small)}
            if !message.isEmpty {Text(verbatim:message).font(.callout).textSelection(.enabled)}
            HStack {
                Spacer()
                Button("閉じる"){dismiss()}.keyboardShortcut(.cancelAction).disabled(busy)
            }
        }.padding(22).frame(width:400)
        .task {
            do {route = try await rex.terminalRoute(snapshot,folder:folder)}
            catch {message = error.localizedDescription}
        }
        .task(id:selected?.id) {
            guard let selected,let route else {return}
            let focus = focusPane
            busy = true
            message = "接続先を確認中…"
            defer {busy = false;self.selected = nil}
            do {
                try await rex.showTerminal(snapshot,folder:folder,route:route,client:selected,focusPane:focus)
                message = focus ? "Rex で接続端末を選択しました。":"選択したアプリにタブの表示を依頼しました。"
            } catch {message = error.localizedDescription}
        }
    }
}
