import SwiftUI

@MainActor final class UpdateMonitor:ObservableObject {
    @Published var checking = false
    @Published var status = ""
    @Published var available:String?
    @Published var source:ReleaseSource?
    let installed = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "0.0.0"

    func check(_ repository:String,automatic:Bool) async {
        guard !checking,let selected = ReleaseSource(repository) else {return}
        let defaults = UserDefaults.standard
        let reminder = ReleaseReminder(defaults:defaults,source:selected)
        if automatic {
            guard defaults.bool(forKey:"updates.daily"),defaults.string(forKey:"updates.source") == repository else {return}
            switch reminder.action(installed:installed) {
            case .quiet:return
            case .show(let tag):
                source = selected
                available = tag
                status = "前回の確認で安定版 "+tag+" が見つかりました。"
                return
            case .check:break
            }
        }
        checking = true
        defer {checking = false}
        source = selected; available = nil; status = "確認中…"
        do {
            let result = try await selected.check(installed:installed)
            guard defaults.string(forKey:"updates.source") == repository else {clear();return}
            reminder.record(result,installed:installed)
            available = result
            status = result.map{"安定版 "+$0+" を利用できます。"} ?? "新しい安定版はありません。"
        } catch {status = error.localizedDescription}
    }
    func postpone() {
        guard let source,available != nil else {return}
        ReleaseReminder(defaults:.standard,source:source).postpone()
        clear()
        status = "24時間、起動時の通知を保留します。今すぐ確認もできます。"
    }
    func clear() {available=nil;source=nil;status=""}
}

struct UpdatePanel:View {
    @ObservedObject var monitor:UpdateMonitor
    let activity:String?
    var suggested = (Bundle.main.object(forInfoDictionaryKey:"TaktReleaseRepository") as? String).flatMap(ReleaseSource.init)
    let backup:()->Void
    @AppStorage("updates.source") private var repository = ""
    @AppStorage("updates.daily") private var automatic = false
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            Text("Takt "+monitor.installed+"  ·  Stable").font(.headline)
            Text("GitHub Releases の公開元").font(.callout)
            TextField("所有者/リポジトリ",text:$repository)
                .disabled(monitor.checking)
                .onChange(of:repository) {_,_ in automatic=false;monitor.clear()}
            if let suggested,repository != suggested.repository {
                HStack {
                    VStack(alignment:.leading,spacing:3) {
                        Text("このビルドの更新先候補").font(.caption).foregroundStyle(.secondary)
                        Text(verbatim:suggested.repository).font(.callout.monospaced()).textSelection(.enabled)
                    }
                    Spacer()
                    Button("候補を使用"){
                        automatic = false
                        monitor.clear()
                        repository = suggested.repository
                    }.disabled(monitor.checking)
                }.padding(10).lens(10)
            }
            if !repository.isEmpty,ReleaseSource(repository) == nil {
                Text("所有者/リポジトリの形式で入力してください。").font(.callout).foregroundStyle(.orange)
            }
            Text("信頼できる配布元を指定してください。確認時は GitHub にリポジトリ名と現在のバージョンを送ります。").foregroundStyle(.secondary)
            Toggle("起動時に更新を確認（1日1回まで）",isOn:$automatic)
                .disabled(ReleaseSource(repository) == nil || monitor.checking)
            HStack {
                Button("今すぐ確認"){Task {await monitor.check(repository,automatic:false)}}
                    .disabled(ReleaseSource(repository) == nil || monitor.checking)
                if let tag = monitor.available,let link = monitor.source?.link(tag) {
                    Link("配布ページへ",destination:link).disabled(activity != nil)
                    Button("24時間保留"){monitor.postpone()}
                }
            }
            Text(monitor.status).font(.callout)
            if let activity {
                Label(activity+" · 作業が終わってから更新してください。",systemImage:"clock").font(.callout)
            }
            ArchiveCheck(expected:monitor.available,busy:activity != nil || monitor.checking)
            Button("データの退避へ",systemImage:"externaldrive",action:backup).disabled(activity != nil)
            Text("更新は手動です。データを退避し、実行中の作業を終えてからアプリを入れ替えてください。").font(.callout).foregroundStyle(.secondary)
        }.fixedSize(horizontal:false,vertical:true)
    }
}

struct ArchiveCheck:View {
    let expected:String?
    let busy:Bool
    @LocalState private var job:Task<ReleaseArchive,Error>?
    @LocalState private var result:ReleaseArchive?
    @LocalState private var problem = ""
    @LocalState private var current = UUID()

    private func reset() {
        current = UUID()
        job?.cancel()
        job = nil
        result = nil
        problem = ""
    }
    private func choose() {
        reset()
        let picker = NSOpenPanel()
        picker.title = "Takt の ZIP と .zip.sha256 を選択"
        picker.allowsMultipleSelection = true
        picker.canChooseDirectories = false
        picker.resolvesAliases = false
        guard picker.runModal() == .OK else {return}
        let files = picker.urls,tag = expected,id = current
        let task = Task.detached(priority:.utility){try ReleaseArchive.inspect(files,expected:tag)}
        job = task
        Task { @MainActor in
            let outcome = await task.result
            guard current == id else {return}
            job = nil
            switch outcome {
            case .success(let value):result = value
            case .failure(let error):problem = error.localizedDescription
            }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:7) {
            HStack {
                Button("ZIP と SHA-256 を照合…",systemImage:"doc.badge.gearshape",action:choose)
                    .disabled(busy || job != nil)
                if job != nil {
                    ProgressView().controlSize(.small)
                    Button("中止",action:reset)
                }
            }
            if let result {
                Label("照合時点で一致 · "+result.description,systemImage:"checkmark.circle")
                Text(verbatim:result.filename).textSelection(.enabled)
                Text(verbatim:result.digest).font(.caption.monospaced()).textSelection(.enabled)
            }
            if !problem.isEmpty {Text(problem).foregroundStyle(.orange)}
            Text("ZIP と .zip.sha256 を一緒に選択します。転送時の破損を調べます。署名と公証は確認しません。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(10).background(.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:10))
            .onChange(of:expected){_,_ in reset()}.onDisappear{reset()}
    }
}
