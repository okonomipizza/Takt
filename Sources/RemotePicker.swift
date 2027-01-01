import SwiftUI

struct DirectoryChoices:View {
    let names:[String]
    let choose:(String)->Void
    var body:some View {
        if names.isEmpty {
            Text("選べるサブフォルダはありません。").font(.callout).foregroundStyle(.secondary)
        } else {
            ScrollView {
                LazyVStack(spacing:3) {
                    ForEach(names,id:\.self) { name in
                        Button {choose(name)} label:{
                            HStack {
                                Image(systemName:"folder").foregroundStyle(Color.accentColor)
                                Text(verbatim:name).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
                            }.padding(7).contentShape(Rectangle())
                        }.buttonStyle(.plain).help(name)
                    }
                }
            }.frame(height:min(140,CGFloat(names.count)*36)).padding(5)
                .background(.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:12))
        }
    }
}

struct RemotePicker:View {
    let host:RexHost
    let rex:Rex
    var actionTitle = "登録"
    let apply:(RemoteFolder)->Void
    @Environment(\.dismiss) private var dismiss
    @LocalState private var server:RemoteServer?
    @LocalState private var route = RemotePickerRoute()
    private var selected:String? {route.terminal?.block}
    private var path:String {route.path}
    @LocalState private var issue = ""
    @LocalState private var busy = false
    @LocalState private var cancelled = false
    @LocalState private var attempt = 0

    @LocalState private var directories:[String]?
    private func browse(_ destination:String,server:RemoteServer,terminal:RemoteTerminal) {
        guard !busy,RemoteFolder.valid(destination) else {return}
        let folder = RemoteFolder(registration:host.id,server:server.server,label:host.label,path:destination,
                                  terminal:.init(session:terminal.session,block:terminal.block))
        busy = true
        issue = ""
        Task {
            defer {busy=false}
            do {
                let names = try await rex.workspaceDirectories(folder)
                guard !cancelled else {return}
                route.path = destination
                directories = names
            } catch {if !cancelled {issue=error.localizedDescription}}
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Label("Remote · "+host.label,systemImage:"server.rack").font(.headline).lineLimit(1)
                Spacer()
                if server != nil {
                    Button("端末を更新",systemImage:"arrow.clockwise"){
                        server = nil
                        directories = nil
                        issue = ""
                        busy = true
                        attempt += 1
                    }.disabled(busy)
                }
            }
            if let server {
                Label(server.routeSummary,systemImage:"checkmark.circle").font(.callout)
                Text("使用する端末を選び、作業フォルダを確認してください。").foregroundStyle(.secondary)
                ScrollView {
                    ForEach(server.terminals){t in
                        Button {route.select(t);directories=nil;issue=""} label:{
                            VStack(alignment:.leading){
                                HStack {
                                    Image(systemName:selected == t.block ? "checkmark.circle.fill":"circle")
                                    Text(verbatim:t.title).fontWeight(.medium)
                                    Spacer()
                                    Text(verbatim:String(t.block.suffix(8))).font(.caption.monospaced()).foregroundStyle(.secondary)
                                }
                                Text(verbatim:t.path.isEmpty ? "作業場所を取得できません。絶対パスを入力してください。":t.path).font(.caption.monospaced())
                            }.padding(9).frame(maxWidth:.infinity,alignment:.leading).lens(10)
                        }.buttonStyle(.plain).disabled(busy)
                    }
                }.frame(maxHeight:155)
                if let selected,let terminal = server.terminals.first(where:{$0.block == selected}) {
                    Text(verbatim:"Session "+String(terminal.session.suffix(8))+"  /  Block "+String(terminal.block.suffix(8)))
                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                TextField("絶対パス",text:Binding(get:{path},set:{route.path=$0;directories=nil;issue=""})).disabled(busy)
                if let terminal = server.terminals.first(where:{$0.block == selected}) {
                    HStack {
                        Button("上の階層",systemImage:"arrow.up") {
                            if let parent = RemoteFolder.parent(of:path) {browse(parent,server:server,terminal:terminal)}
                        }.disabled(RemoteFolder.parent(of:path) == nil)
                        Button("端末の現在地",systemImage:"terminal") {
                            browse(terminal.path,server:server,terminal:terminal)
                        }.disabled(!RemoteFolder.valid(terminal.path))
                        Spacer()
                        Button(directories == nil ? "フォルダを探す" : "再読込",systemImage:"folder") {
                            browse(path,server:server,terminal:terminal)
                        }.disabled(!RemoteFolder.valid(path))
                    }.disabled(busy)
                    if let directories {
                        DirectoryChoices(names:directories){name in
                            browse(path+"/"+name,server:server,terminal:terminal)
                        }.disabled(busy)
                    }
                }
                Text("ファイルを開くと Rex 経由で一時コピーを取得します。接続中断時はリモートの /tmp に一時ファイルが残ることがあります。").font(.callout)
            }
            if busy {ProgressView().controlSize(.small)}
            if !issue.isEmpty {Text(issue).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)}
            HStack {
                Button("キャンセル"){cancelled=true;dismiss()}.keyboardShortcut(.cancelAction)
                Spacer()
                if let server {
                    let terminal = server.terminals.first(where:{$0.block == selected})
                    Button(actionTitle) {
                        guard let terminal else {return}
                        let folder = RemoteFolder(registration:host.id,server:server.server,label:host.label,path:path,
                                                  terminal:.init(session:terminal.session,block:terminal.block))
                        busy = true
                        Task {
                            defer {busy=false}
                            do {
                                _ = try await rex.setupTarget(URL(fileURLWithPath:folder.path,isDirectory:true),remote:folder)
                                guard !cancelled else {return}
                                dismiss()
                                apply(folder)
                            } catch {issue=error.localizedDescription}
                        }
                    }.disabled(busy || terminal == nil || !RemoteFolder.valid(path))
                } else {Button("再接続"){attempt+=1}.disabled(busy)}
            }
        }.padding(22).frame(width:460).onDisappear{cancelled=true}.task(id:attempt) {
            busy=true;issue=""
            defer {busy=false}
            do {
                let result = try await rex.remote(host,expected:route.serverID)
                guard !cancelled,!Task.isCancelled else {return}
                issue = try route.update(result)
                server = result
            } catch {if !cancelled && !Task.isCancelled {issue=error.localizedDescription}}
        }
    }
}
