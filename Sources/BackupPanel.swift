import SwiftUI
import AppKit

struct BackupPanel:View {
    let store:Backups
    @Binding var working:Bool
    let restored:()->Void
    @AppStorage("trash.expire") private var cleanup = false
    @LocalState private var confirmCleanup = false
    @AppStorage("backup.daily") private var automatic = true
    @LocalState private var selected:Archive?
    @LocalState private var message = ""
    @LocalState private var confirm = false

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Takt-"+String(Int(Date().timeIntervalSince1970))+".taktbackup"
        guard panel.runModal() == .OK, let file = panel.url else {return}
        guard !FileManager.default.fileExists(atPath:file.path) else {message="新しいファイル名を選択してください。";return}
        let settings = BackupPreferences(.standard)
        working = true
        message = "バックアップ作成中…"
        Task {
            defer {working = false}
            do {
                try await Task.detached { [store] in
                    try store.save(store.capture(settings),to:file)
                }.value
                message = "保存しました。"+file.lastPathComponent
            } catch {message=error.localizedDescription}
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = store.directory
        guard panel.runModal() == .OK,let file = panel.url else {return}
        working = true
        message = "読み込み中…"
        Task {
            defer {working=false}
            do {
                selected = try await Task.detached { [store] in try store.read(file) }.value
                message = file.lastPathComponent
                confirm = true
            } catch {message=error.localizedDescription}
        }
    }

    private func restore(_ archive:Archive,recording:Bool = false) {
        working = true
        message = "検証と退避を実行中…"
        let settings = BackupPreferences(.standard)
        Task {
            defer {working=false;selected=nil}
            do {
                try await Task.detached { [store] in try store.restore(archive,current:settings) }.value
                archive.settings.apply(.standard,restoreRecording:recording)
                restored()
                message = "復元しました。実データに切り替える前に接続先を確認してください。"
            } catch {message=error.localizedDescription}
        }
    }

    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("バックアップと復元").font(.headline)
            Text("会話、引用したコード、承認履歴、作業パス、表示設定、録音キーと録音方式を保存します。ファイルは暗号化されません。安全な場所を選んでください。")
            Text("API キー、録音データ、マイクの識別子、プロジェクトの実ファイルは含みません。").foregroundStyle(.secondary)
            Toggle("ゴミ箱に移して30日後に自動削除",isOn:Binding(get:{cleanup},set:{enabled in
                if enabled {confirmCleanup = true} else {cleanup = false}
            }))
            .alert("30日経過した会話を完全に削除しますか？",isPresented:$confirmCleanup) {
                Button("キャンセル",role:.cancel){}
                Button("自動削除を有効にする",role:.destructive){cleanup = true}
            } message:{
                Text("次回の起動・更新時から、既存のゴミ箱も対象になります。ワークスペース内の会話、分岐、下書き、実行履歴を削除します。実行中の項目は保留します。実ファイルとバックアップは残ります。")
            }
            Toggle("実データを開く日に自動で保存（直近7日分）",isOn:$automatic)
            HStack {
                Button("書き出す…",action:export)
                Button("復元…",action:choose)
                Spacer()
                Button("保存場所"){NSWorkspace.shared.selectFile(nil,inFileViewerRootedAtPath:store.directory.path)}
            }
            if working {ProgressView().controlSize(.small)}
            if !message.isEmpty {Text(message).font(.callout).textSelection(.enabled)}
        }.fixedSize(horizontal:false,vertical:true).disabled(working)
        .alert("現在のデータを置き換えますか？",isPresented:$confirm,presenting:selected) { archive in
            Button("キャンセル",role:.cancel){selected=nil}
            if let key = archive.settings.recording {
                Button("この Mac の録音設定を残して復元",role:.destructive){restore(archive)}
                Button("録音設定も復元（"+key.label+"）",role:.destructive){restore(archive,recording:true)}
            } else {
                Button("退避して復元",role:.destructive){restore(archive)}
            }
        } message:{ archive in
            Text(archive.created.formatted()+" のバックアップです。自分で作成したファイルだけを選んでください。現在の保存済みデータを退避し、入力欄の未保存内容を破棄します。Jev はオフになります。入力マイクはこの Mac の設定を維持します。")
        }
    }
}

struct SessionPanel:View {
    let session:LocalSession
    let database:URL
    @Binding var working:Bool
    let apply:(SessionFile)->Void
    @LocalState private var notice = ""
    @LocalState private var pending:SessionFile?
    @LocalState private var confirm = false

    private func transfer(importing:Bool) {
        let panel:NSSavePanel = importing ? NSOpenPanel():NSSavePanel()
        if let open = panel as? NSOpenPanel {
            open.canChooseDirectories = false
            open.allowsMultipleSelection = false
        } else {panel.nameFieldStringValue = "Takt-session.jsonl"}
        guard panel.runModal() == .OK,let url = panel.url else {return}
        working = true
        notice = ""
        Task {
            defer {working = false}
            do {
                if importing {
                    pending = try await Task.detached {
                        let info = try url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
                        guard info.isRegularFile == true,let size = info.fileSize,size <= SessionFile.limit else {throw SessionFile.invalid}
                        return try SessionFile(Data(contentsOf:url))
                    }.value
                    confirm = true
                } else {
                    try await Task.detached { [session,database] in
                        let bytes = try SessionFile.export(session,from:database)
                        try bytes.write(to:url,options:.withoutOverwriting)
                    }.value
                    notice = "保存しました。"+url.lastPathComponent
                }
            } catch {notice = error.localizedDescription}
        }
    }

    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            Text("会話の交換 · "+session.title).font(.headline).lineLimit(1)
            Text("全分岐の本文・追加指示・引用を暗号化せずに保存します。共有前に機密情報が含まれていないか確認してください。").font(.callout)
            HStack {
                Button("JSONL に書き出す…"){transfer(importing:false)}
                Button("新規セッションに読み込む…"){transfer(importing:true)}
            }
            if !notice.isEmpty {Text(notice).font(.callout)}
        }.disabled(working)
        .alert("新しいセッションを作成しますか？",isPresented:$confirm,presenting:pending){file in
            Button("キャンセル",role:.cancel){pending=nil}
            Button("読み込む"){apply(file);pending=nil}
        } message:{file in
            Text("「"+file.title+"」の会話を現在のワークスペースに追加します。分岐を含めて "+String(file.branches)+" 枝、"+String(file.count)+" 件です。外部 Agent の実行は再開しません。信頼できるファイルだけを読み込んでください。")
        }
    }
}
