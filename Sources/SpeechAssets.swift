import SwiftUI
import Combine
@preconcurrency import Speech

@MainActor final class JapaneseAssets:ObservableObject {
    static let shared = JapaneseAssets()
    enum State:Equatable {
        case checking, missing, waiting, downloading, installed, unsupported, failed
        var label:String {
            switch self {
            case .checking:"確認中…"
            case .missing:"未インストール"
            case .waiting:"Apple に要求済み · ダウンロード開始待ち"
            case .downloading:"ダウンロード中…"
            case .installed:"インストール済み"
            case .unsupported:"この環境では利用できません"
            case .failed:"準備できませんでした。通信と空き容量を確認してください。"
            }
        }
    }
    @Published private(set) var state = State.checking
    @Published private(set) var running = false
    private var installing = false
    private var checking = false
    private var revision = 0
    private let check:() async -> State
    private let install:() async throws -> Void
    init(check:@escaping () async -> State,install:@escaping () async throws -> Void) {
        self.check = check
        self.install = install
    }
    convenience init() {
        self.init(check:{
            await Self.preferred()?.state ?? .unsupported
        },install:{
            guard let option = await Self.preferred() else {throw Failure("日本語の音声入力に対応していません。")}
            guard option.state == .missing else {return}
            if let request = try await AssetInventory.assetInstallationRequest(supporting:[option.module.analyzerModule]) {
                try await request.downloadAndInstall()
            }
        })
    }
    static func installedModule() async -> JapaneseModule? {
        guard let option = await preferred(),option.state == .installed else {return nil}
        return option.module
    }
    static func preferredIndex(_ states:[State]) -> Int? {
        for state in [State.installed,.downloading,.missing,.failed] {
            if let index = states.firstIndex(of:state) {return index}
        }
        return nil
    }
    private static func preferred() async -> (module:JapaneseModule,state:State)? {
        let japanese = Locale(identifier:"ja-JP")
        var modules:[JapaneseModule] = []
        if SpeechTranscriber.isAvailable,let locale = await SpeechTranscriber.supportedLocale(equivalentTo:japanese) {
            modules.append(.speech(SpeechTranscriber(locale:locale,preset:.progressiveTranscription)))
        }
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo:japanese) {
            modules.append(.dictation(DictationTranscriber(locale:locale,preset:.progressiveLongDictation)))
        }
        var states:[State] = []
        for module in modules {
            switch await AssetInventory.status(forModules:[module.analyzerModule]) {
            case .installed:return (module,.installed)
            case .supported:states.append(.missing)
            case .downloading:states.append(.downloading)
            case .unsupported:states.append(.unsupported)
            @unknown default:states.append(.failed)
            }
        }
        guard let index = preferredIndex(states) else {return nil}
        return (modules[index],states[index])
    }
    func refresh() async {
        guard !checking else {return}
        checking = true
        running = true
        let generation = revision
        let latest = await check()
        checking = false
        guard generation == revision else {return}
        state = installing && latest == .missing ? .waiting:latest
        running = installing
    }
    func confirmedInstall() async {
        guard !running,state == .missing else {return}
        await refresh()
        guard !running,state == .missing else {return}
        installing = true
        running = true
        state = .waiting
        // The system may continue downloading even after a transient error.
        try? await install()

        let latest = await check()
        revision += 1
        installing = false
        running = false
        state = latest == .missing ? .failed:latest
    }
}

struct JapaneseAssetsPanel:View {
    @ObservedObject private var assets = JapaneseAssets.shared
    @LocalState private var confirming = false
    var body:some View {
        JapaneseAssetsRow(state:assets.state,running:assets.running,
                          refresh:{Task {await assets.refresh()}},request:{confirming = true})
            .task {await assets.refresh()}
            .task(id:assets.state == .waiting || assets.state == .downloading) {
                while assets.state == .waiting || assets.state == .downloading {
                    do {try await Task.sleep(for:.seconds(5))} catch {return}
                    await assets.refresh()
                }
            }
            .alert("日本語の音声入力データを追加しますか？",isPresented:$confirming) {
                Button("キャンセル",role:.cancel){}
                Button("ダウンロード"){Task {await assets.confirmedInstall()}}
            } message:{
                Text("Apple からこの Mac にダウンロードします。通信量とディスク容量を使います。録音は開始しません。")
            }
    }
}

struct JapaneseAssetsRow:View {
    let state:JapaneseAssets.State
    let running:Bool
    let refresh,request:()->Void
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Label("日本語の音声入力データ",systemImage:"waveform")
                Spacer()
                if running {ProgressView().controlSize(.small)}
                Button("再確認",action:refresh).disabled(running && state != .waiting && state != .downloading)
            }
            Text(state.label).font(.callout).foregroundStyle(.secondary)
            if state == .waiting || state == .downloading {
                Text("設定を閉じても処理は続きます。再確認でダウンロードが重複することはありません。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if state == .missing {
                Button("Apple からダウンロード…",action:request).disabled(running)
            }
            if state == .installed {
                Text("「マイクと日本語入力を試す」で、この Mac での認識可否と権限を確認してください。").font(.caption)
            }
        }.padding(12).background(.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:12))
    }
}
