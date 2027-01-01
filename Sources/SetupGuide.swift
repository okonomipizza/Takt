import SwiftUI
import AVFoundation
import Speech

struct SetupMachines:View {
    @Binding var terminals:LocalTerminalChoices
    let hosts:[RexHost]
    var diagnoses:[RexHost:HostDiagnosis] = [:]
    var check:((RexHost)->Void)? = nil
    var reopen:(()->Void)? = nil
    let select:(RexHost?)->Void

    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Text("この Mac の Takt Server を使用します。").foregroundStyle(.secondary)
            VStack(alignment:.leading) {
                HStack {
                    Label("この Mac",systemImage:"laptopcomputer")
                    Spacer()
                    Button("フォルダを選ぶ…"){select(nil)}.disabled(terminals.selected == nil)
                }
                if !terminals.options.isEmpty {
                    Picker("実行環境",selection:$terminals.block) {
                        Text("端末を選択").tag(String?.none)
                        ForEach(Array(terminals.options.enumerated()),id:\.element.block) { index,item in
                            Text("\(index+1) · \(item.sessions.first?.label ?? "") · \(item.block.prefix(8))").tag(Optional(item.block))
                        }
                    }.lineLimit(1)
                    if let reopen {
                        Button("現在のワークスペースで使う",action:reopen).disabled(terminals.selected == nil)
                    }
                    if let selected = terminals.selected {
                        Text(selected.block).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }.padding(12).lens(12)
            if terminals.options.isEmpty {Text("Takt Server を再接続してください。").font(.callout)}
            ForEach(hosts){host in
                VStack(alignment:.leading,spacing:8) {
                    HStack {
                        Label(host.label,systemImage:"server.rack").lineLimit(1)
                        Spacer()
                        if let check {
                            Button("診断"){check(host)}.disabled(!host.usable)
                                .help("この登録先への Rex CLI の接続を確認します。")
                        }
                        Button("リモートを選ぶ…"){select(host)}.disabled(!host.usable)
                    }
                    if let result = diagnoses[host] {
                        Label(result.message,systemImage:result == .reachable ? "checkmark.circle":"exclamationmark.triangle")
                            .font(.callout).foregroundStyle(result == .reachable ? Color.secondary:Color.orange)
                            .fixedSize(horizontal:false,vertical:true)
                    }
                }.padding(12).lens(12)
            }
        }
    }
}

struct SetupAgentRow:View {
    let agent:Harness
    let missing:Bool
    let report:String?
    let check:()->Void
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text(agent.rawValue).fontWeight(.medium)
                Spacer()
                if report == nil {
                    Text(missing ? "CLI が見つかりません":"未確認").font(.caption).foregroundStyle(.secondary)
                }
                Button(report == nil ? "起動確認":"再確認",action:check).disabled(missing)
            }
            if let report {
                Text(verbatim:report).font(.callout).fixedSize(horizontal:false,vertical:true)
                    .textSelection(.enabled).lineSpacing(3)
            }
        }.padding(12).lens(12)
    }
}

struct SetupGuide:View {
    @LocalState private var rex = Rex()
    let preferred:Snapshot?
    let currentPath:String?
    let apply:(SetupTarget)->Void
    @Environment(\.dismiss) private var dismiss
    @LocalState private var hosts:[RexHost] = []
    @LocalState private var diagnoses:[RexHost:HostDiagnosis] = [:]
    @LocalState private var terminals = LocalTerminalChoices()
    @LocalState private var picker:RexHost?
    @LocalState private var target:SetupTarget?
    @LocalState private var voice = false
    @LocalState private var results:[Harness:String] = [:]
    @LocalState private var issue = ""
    @LocalState private var work:Task<Void,Never>?

    private func run(_ operation:@escaping @MainActor () async throws -> Void) {
        issue = ""
        work = Task { @MainActor in
            defer {work = nil}
            do {try await operation()}
            catch {if !Task.isCancelled {issue = error.localizedDescription}}
        }
    }

    private func detect() {
        run {
            hosts = []
            diagnoses = [:]
            do {hosts = try await rex.hosts()} catch {issue = error.localizedDescription}
            try Task.checkCancellation()
            do {
                let items = try await rex.localOptions()
                try Task.checkCancellation()
                terminals.refresh(items,preferred:preferred)
            } catch {
                terminals = LocalTerminalChoices()
                throw error
            }
        }
    }

    private func choose(_ url:URL,_ remote:RemoteFolder?) {
        run {
            if remote == nil {
                guard let selected = terminals.selected else {throw Failure("端末を選択してください。")}
                try await rex.selectLocalTerminal(selected)
            }
            let verified = try await rex.setupTarget(url,remote:remote)
            try Task.checkCancellation()
            target = verified
            results = [:]
        }
    }

    private func select(_ host:RexHost?) {
        if let host {picker = host;return}
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK,let url = panel.url {choose(url.resolvingSymlinksInPath(),nil)}
    }

    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Text(voice ? "3 / 3   音声とショートカット":target == nil ? "1 / 3   ワークスペースを選択":"2 / 3   Agent の確認").font(.title3.bold())
                Spacer()
                if work != nil {ProgressView().controlSize(.small)}
            }
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    if let target {
                        Label(target.label,systemImage:"folder").font(.headline)
                        Text(verbatim:target.root.path).font(.callout.monospaced()).textSelection(.enabled)
                        if voice {
                            Text("マイク \(AVCaptureDevice.authorizationStatus(for:.audio) == .authorized ? "許可済み":"未許可")　\(VoiceEngine.usesWhisper ? "Whisper" : SFSpeechRecognizer.authorizationStatus() == .authorized ? "音声認識 許可済み":"音声認識 未許可")")
                            Text("初回は 右⌘ 長押し で権限を確認します。拒否済みの場合はシステム設定の「プライバシーとセキュリティ」で変更できます。").font(.callout)
                            VoiceHelp()
                        } else {
                            Text("実行環境  "+target.session+" · "+target.block).textSelection(.enabled).font(.caption).foregroundStyle(.secondary)
                            Text("選択した場所で CLI を起動し、Pi はモデル一覧も確認します。質問は送らず、認証や推論は試しません。後からでも確認できます。")
                            ForEach(Harness.allCases,id:\.self){agent in
                                SetupAgentRow(agent:agent,missing:target.remote == nil && agent.executable == nil,
                                              report:results[agent]) {
                                    results[agent] = "接続先を確認中…"
                                    run {
                                        do {
                                            let report = try await rex.checkSetupAgent(agent,target:target) { @MainActor status in
                                                if !Task.isCancelled {results[agent] = status}
                                            }
                                            try Task.checkCancellation()
                                            results[agent] = report
                                        } catch {
                                            if !Task.isCancelled {results[agent] = "確認できませんでした。"+error.localizedDescription}
                                        }
                                    }
                                }
                            }
                        }
                    } else if work == nil {
                        SetupMachines(terminals:$terminals,hosts:hosts,diagnoses:diagnoses,check:{ host in
                            diagnoses[host] = nil
                            run {
                                let report = try await rex.diagnoseHost(host)
                                try Task.checkCancellation()
                                diagnoses[host] = report
                            }
                        },reopen:currentPath.map { path in
                            {choose(URL(fileURLWithPath:path,isDirectory:true),nil)}
                        },select:select)
                        Button("再検出"){detect()}
                    } else {Text("Takt Server で接続先を確認中…")}
                    if !issue.isEmpty {Text(issue).foregroundStyle(.orange).textSelection(.enabled)}
                }.frame(maxWidth:.infinity,alignment:.leading).padding(3).disabled(work != nil)
            }
            HStack {
                Button("閉じる"){work?.cancel();dismiss()}.keyboardShortcut(.cancelAction)
                Spacer()
                if let target {
                    Button("戻る"){
                        issue = ""
                        if voice {voice = false} else {self.target = nil;detect()}
                    }.disabled(work != nil)
                    Button(voice ? "開く":"次へ"){
                        issue = ""
                        if voice {
                            run {
                                let verified = try await rex.setupTarget(target.root,remote:target.remote,expected:target)
                                try Task.checkCancellation()
                                apply(verified)
                                dismiss()
                            }
                        } else {voice = true}
                    }.disabled(work != nil).keyboardShortcut(.defaultAction)
                }
            }
        }.padding(22).frame(width:480,height:410)
        .onAppear {if target == nil && work == nil {detect()}}
        .onDisappear {work?.cancel()}
        .sheet(item:$picker){host in
            RemotePicker(host:host,rex:rex,actionTitle:"選択"){folder in
                choose(URL(fileURLWithPath:folder.path,isDirectory:true),folder)
            }
        }
    }
}
