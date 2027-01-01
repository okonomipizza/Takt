import Foundation
import Security
import Combine

enum TaktIntent:String, CaseIterable, Sendable {
    case priorJob, nextJob, failedJob, followJob
    case selectLines, explainLines, editLines
    case previousDiffLine, nextDiffLine, extendDiffUp, extendDiffDown, selectHead, selectWorktree
    case previousVisual, nextVisual, latestVisual
    case revealBranch, foldBranch
    case nextBranch, previousBranch, nextSession, previousSession, nextFile, previousFile, openFile, openFolder
    case fork, forkExplore, forkReview, forkAlternative, parentBranch, returnToChild, mainBranch, openBranch, mergeReview, mergeSource, expandDiff, closeDiff, citeSelection, replaceCitation, diagram, preview, hideFiles
    case quotePartial, showReferences, pinSelection, toMemo, toCodex, toPi, stageReview, commitReview, settings, files, code, diff, conflictDiff, failedCommand, refresh, newSpace, openSession, newSession, removeSession, removeSpace, unknown
    var requiresLocalLines:Bool {self == .selectLines || self == .explainLines || self == .editLines}
    var jevCandidate:Bool {self != .removeSpace && self != .removeSession && !requiresLocalLines}
    var forkPurpose:BranchPurpose? {
        switch self {
        case .fork: .ask
        case .forkExplore: .explore
        case .forkReview: .review
        case .forkAlternative: .alternative
        default: nil
        }
    }
    var title:String {
        switch self {
        case .editLines: "指定行だけの修正依頼を下書き"
        case .explainLines: "指定行を引用して説明依頼を下書き"
        case .selectLines: "行番号で範囲を選択"
        case .previousDiffLine: "差分の前の行"
        case .nextDiffLine: "差分の次の行"
        case .extendDiffUp: "差分を上に広げる"
        case .extendDiffDown: "差分を下に広げる"
        case .selectHead: "変更前を選択"
        case .selectWorktree: "変更後を選択"
        case .previousVisual: "前の成果物"
        case .nextVisual: "次の成果物"
        case .latestVisual: "最新の成果物"
        case .revealBranch: "現在の分岐を展開"
        case .foldBranch: "現在の分岐を折り畳む"
        case .nextBranch: "次の分岐"
        case .previousBranch: "前の分岐"
        case .nextSession: "次のセッション"
        case .previousSession: "前のセッション"
        case .openFile: "ファイルを開く"
        case .openFolder: "フォルダを開く"
        case .nextFile: "次のファイル"
        case .previousFile: "前のファイル"
        case .fork: "質問用に分岐"
        case .forkExplore: "調査用に分岐"
        case .forkReview: "レビュー用に分岐"
        case .forkAlternative: "別案として分岐"
        case .parentBranch: "親の会話に戻る"
        case .returnToChild: "直前の子の分岐へ進む"
        case .mainBranch: "メインの会話に戻る"
        case .openBranch: "分岐を開く"
        case .mergeSource: "合流時の会話を開く"
        case .mergeReview: "親への合流を確認"
        case .expandDiff: "差分を左右に拡大"
        case .closeDiff: "左右比較を閉じる"
        case .replaceCitation: "古い引用を差し替える"
        case .citeSelection: "選択範囲を引用"
        case .diagram: "図解を表示"
        case .preview: "プレビューを表示"
        case .hideFiles: "ファイルツリーを隠す"
        case .quotePartial: "途中の回答を引用"
        case .showReferences: "引用一覧を開く"
        case .pinSelection: "選択範囲を固定"
        case .toMemo: "宛先をメモに変更"
        case .toCodex: "宛先を Codex に変更"
        case .toPi: "宛先を Pi に変更"
        case .stageReview: "選択ファイルをステージ"
        case .commitReview: "コミットを確認"
        case .settings: "設定を開く"
        case .files: "ファイルツリーを表示"
        case .code: "コードを表示"
        case .diff: "差分を表示"
        case .priorJob: "前のコマンドを表示"
        case .nextJob: "次のコマンドを表示"
        case .failedJob: "失敗したコマンドを表示"
        case .followJob: "最新の実行を追う"
        case .failedCommand: "直近の失敗コマンドの依頼へ移動"
        case .conflictDiff: "直近の競合の差分を表示"
        case .refresh: "一覧を更新"
        case .newSpace: "ワークスペースを追加"
        case .openSession: "セッションを開く"
        case .newSession: "セッションを追加"
        case .removeSession: "セッションの削除を確認"
        case .removeSpace: "ワークスペースの削除を確認"
        case .unknown: "それ以外・曖昧・編集依頼"
        }
    }
    static func local(_ input:String) -> Self {
        switch OperationRequest.clean(input) {
        case "差分の前の行","差分の前の行へ": .previousDiffLine
        case "差分の次の行","差分の次の行へ": .nextDiffLine
        case "差分を上に広げる","差分を上に広げて": .extendDiffUp
        case "差分を下に広げる","差分を下に広げて": .extendDiffDown
        case "変更前を選択","変更前を選択して": .selectHead
        case "変更後を選択","変更後を選択して": .selectWorktree
        case "途中の回答を引用","途中の回答を引用して","中断した回答を引用して","未確定の回答を引用して": .quotePartial
        case "引用一覧を開いて","引用一覧を開く","引用を見せて","引用を確認して": .showReferences
        case "選択範囲を固定","選択を固定","ここを固定して","選択を固定して": .pinSelection
        case "宛先をメモに","メモに切り替えて": .toMemo
        case "宛先をcodexに","codexに切り替えて","コーデックスに切り替えて": .toCodex
        case "宛先をpiに","piに切り替えて","パイに切り替えて": .toPi
        case "ステージして","選択ファイルをステージ","ステージ": .stageReview
        case "コミット","コミットして","コミットを確認": .commitReview
        case "現在地を表示して","今の会話を表示して","この分岐を展開して","現在の分岐を展開","会話ツリーを開いて": .revealBranch
        case "現在の分岐を折り畳む","この分岐を折り畳んで","この分岐を折りたたんで","この枝を閉じて": .foldBranch
        case "次の分岐","次の分岐に移動","次の分岐を開いて","次の枝へ": .nextBranch
        case "前の分岐","前の分岐に移動","前の分岐を開いて","前の枝へ": .previousBranch
        case "次のセッション","次のセッションを開いて","次のセッションへ": .nextSession
        case "前のセッション","前のセッションを開いて","前のセッションへ": .previousSession
        case "ファイルを開く","ファイルを開いて": .openFile
        case "フォルダを開く","フォルダを開いて","フォルダーを開いて": .openFolder
        case "次のファイル","次のファイルを開いて","次のファイルへ": .nextFile
        case "前のファイル","前のファイルを開いて","前のファイルへ": .previousFile
        case "調査用に分岐","調査用に分岐して","調査で分岐して","調査のために分岐して": .forkExplore
        case "レビュー用に分岐","レビュー用に分岐して","レビューで分岐して","レビューのために分岐して": .forkReview
        case "別案として分岐","別案として分岐して","別案用に分岐して","別案で分岐して": .forkAlternative
        case "質問用に分岐","質問用に分岐して","分岐して","ここから分岐","ここから分岐して","最後の発言から分岐","最後の発言から分岐して": .fork
        case "親に戻って","親に戻る","親の会話に戻る","親の会話に戻って","一つ上に戻って": .parentBranch
        case "さっきの分岐に戻って","直前の分岐に戻って","元の分岐に進んで","直前の子の分岐へ進む": .returnToChild
        case "メインに戻る","メインに戻って","メインの会話に戻って","メインの会話に戻る": .mainBranch
        case "分岐を開いて","分岐を開く","分岐を選んで": .openBranch
        case "合流元を開いて","合流元を見せて","合流時の会話を開いて","合流時の会話を開く","直前の合流元を開いて": .mergeSource
        case "合流を確認","合流を確認して","親に合流して","合流して","親への合流を確認": .mergeReview
        case "差分を拡大","差分を拡大して","diffを拡大して","左右比較","左右に並べて","差分を左右に拡大": .expandDiff
        case "左右比較を閉じて","左右比較を閉じる","拡大を終了","左右比較を終了して": .closeDiff
        case "引用を差し替えて","古い引用を差し替えて","引用を差し替える","古い引用を差し替える": .replaceCitation
        case "選択範囲を引用","選択範囲を引用して","選択箇所を引用して","ここを引用して": .citeSelection
        case "前の成果物","前の版","前の版に戻って","一つ前の版を見せて": .previousVisual
        case "次の成果物","次の版","次の版を見せて": .nextVisual
        case "最新の成果物","最新版","最新版に戻って","最新の版を見せて": .latestVisual
        case "図解","図解を表示","図解を開いて","図解を見せて": .diagram
        case "プレビュー","プレビューを表示","プレビューを開いて","previewを開いて": .preview
        case "ファイラーを閉じて","ファイラーを閉じる","ファイラーを隠して","ファイル一覧を閉じて","ファイルツリーを隠す","ファイルツリーを隠して","ファイルツリーを閉じて": .hideFiles
        case "設定","設定を開いて","設定を開く": .settings
        case "ファイラーを開いて","ファイラーを開く","ファイラーを表示して","ファイルツリーを開いて","ファイル一覧","ファイルを表示","ファイルツリーを表示": .files
        case "コード","コードを表示","コードを見せて": .code
        case "前のコマンドを表示","前のコマンドを表示して": .priorJob
        case "次のコマンドを表示","次のコマンドを表示して": .nextJob
        case "失敗したコマンドを表示","失敗したコマンドを表示して": .failedJob
        case "最新の実行を追う","最新の実行を追って": .followJob
        case "失敗したコマンドの依頼を開いて","最後に失敗したコマンドの依頼へ","直近の失敗コマンドの依頼へ移動","コマンドが失敗した会話に戻って": .failedCommand
        case "競合の差分","競合の差分を見せて","競合の差分を開いて","競合のdiffを開いて","直近の競合の差分を表示","次の競合ファイル": .conflictDiff
        case "diff","差分を表示","差分を見せて","diffを開いて": .diff
        case "更新","一覧を更新": .refresh
        case "ワークスペース追加","ワークスペースを追加","ワークスペースを追加して": .newSpace
        case "セッションを開いて","セッションを開く","セッション切り替え": .openSession
        case "セッション追加","セッションを追加","セッションを追加して": .newSession
        case "セッションを削除","セッションを削除して": .removeSession
        case "ワークスペースを削除","ワークスペースを削除して": .removeSpace
        default: .unknown
        }
    }
}
struct JevTrial {
    var key = ""
    var model:String?
    func selected(_ saved:String) -> String {key.isEmpty ? saved : (model ?? saved)}
    func save(current:String,replacing:Bool,store:(String,Bool)throws -> Void) throws -> String {
        let choice = selected(current)
        guard !choice.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
            throw Failure("モデルを選んでください。")
        }
        try store(try JevKey.validated(key),replacing)
        return choice
    }
}

enum JevKey {
    #if PROBE || RENDER_TEST || APP_RESTART_TEST
    // Test processes must never share the installed app's Keychain item.
    static let service = "local.takt.fixture.jev." + UUID().uuidString
    #else
    static let service = "local.takt.pilot.jev"
    #endif
    static var query:[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrAccount as String:"typesafe",
         kSecAttrService as String:service]
    }
    static func check(_ status:OSStatus) throws {
        guard status == errSecSuccess else {
            if status == errSecItemNotFound { throw Failure("保存済みの API キーがありません。") }
            throw Failure("Keychain を利用できません（\(status)）。")
        }
    }
    enum Presence:String {
        case saved = "保存済み", missing = "未保存", unavailable = "確認できません"
        init(status:OSStatus) {
            switch status {
            case errSecSuccess:self = .saved
            case errSecItemNotFound:self = .missing
            default:self = .unavailable
            }
        }
    }
    static func presence() -> Presence {
        // Only check for an item. Never request its data on opening Settings.
        Presence(status:SecItemCopyMatching(query as CFDictionary,nil))
    }
    static func validated(_ key:String) throws -> String {
        let key = key.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !key.isEmpty,key.utf8.allSatisfy({(33...126).contains($0)}) else { throw Failure("キーの形式を確認してください。") }
        return key
    }
    static func store(_ key:String,replacing:Bool) throws {
        let key = try validated(key)
        let data = [kSecValueData as String:Data(key.utf8)]
        if replacing {
            try check(SecItemUpdate(query as CFDictionary,data as CFDictionary))
        } else {
            let status = SecItemAdd(query.merging(data){_,v in v} as CFDictionary,nil)
            if status == errSecDuplicateItem {throw Failure("すでにキーがあります。置き換える場合は再度確認してください。")}
            try check(status)
        }
    }
    static func remove() throws {try check(SecItemDelete(query as CFDictionary))}
    static func read() throws -> String {
        var q=query
        q[kSecReturnData as String]=true
        var result:CFTypeRef?
        try check(SecItemCopyMatching(q as CFDictionary,&result))
        guard let data=result as? Data, let key=String(data:data,encoding:.utf8), !key.isEmpty else {throw Failure("キーを読み込めません。")}
        return key
    }
}

// One owner per panel. Cancellation invalidates the result even when an
// already submitted request completes after the user chose a manual action.
@MainActor final class JevOperation:ObservableObject {
    @Published private(set) var waiting = false
    private var task:Task<Void,Never>?
    private var deadline:Task<Void,Never>?
    private var active:UUID?

    func cancel() {
        active = nil
        task?.cancel()
        deadline?.cancel()
        task = nil
        deadline = nil
        waiting = false
    }

    func start<Value:Sendable>(timeout:Duration = .seconds(12),
                               work:@escaping @Sendable () async throws -> Value,
                               success:@escaping (Value)->Void,
                               failure:@escaping (String)->Void) {
        cancel()
        let token = UUID()
        active = token
        waiting = true
        deadline = Task { [weak self] in
            do {try await Task.sleep(for:timeout)} catch {return}
            guard let self,self.active == token else {return}
            self.cancel()
            failure("Jev の応答が時間内に届きませんでした。")
        }
        task = Task { [weak self] in
            do {
                try Task.checkCancellation()
                let value = try await work()
                guard let self,self.active == token else {return}
                self.finish()
                success(value)
            } catch {
                guard let self,self.active == token else {return}
                self.finish()
                failure(Self.description(error))
            }
        }
    }

    private func finish() {
        active = nil
        deadline?.cancel()
        deadline = nil
        task = nil
        waiting = false
    }
    static func description(_ error:Error) -> String {
        if let error = error as? URLError {
            switch error.code {
            case .timedOut:return "Jev の応答が時間内に届きませんでした。"
            case .notConnectedToInternet,.networkConnectionLost:return "ネットワーク接続が切れました。"
            default:return "TypeSafe AI に接続できませんでした。"
            }
        }
        if error is DecodingError {return "Jev の応答形式を確認できませんでした。"}
        return error.localizedDescription
    }
}

struct JevReceipt:Codable,Sendable {
    struct Usage:Codable,Sendable {
        let input_tokens,output_tokens:Int
    }
    let model:String
    let usage:Usage
    var valid:Bool {
        !model.isEmpty && model.utf8.count <= 128 &&
        model.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) ||
            (97...122).contains($0) || "-._:/+".utf8.contains($0) } &&
        usage.input_tokens >= 0 && usage.output_tokens >= 0
    }
    static func read(_ data:Data)->Self? {
        guard let value = try? JSONDecoder().decode(Self.self,from:data),value.valid else {return nil}
        return value
    }
    var summary:String {
        "応答モデル · "+model+"\nトークン · 入力 "+String(usage.input_tokens)+" / 出力 "+String(usage.output_tokens)
    }
}

final class JevClient:NSObject,URLSessionTaskDelegate {
    #if PROBE
    private let fixture:URLProtocol.Type?
    override init() {fixture=nil;super.init()}
    init(fixture:URLProtocol.Type) {self.fixture=fixture;super.init()}
    #endif
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping @Sendable (URLRequest?)->Void) {
        completionHandler(nil)
    }
    func request(body:Data? = nil,trialKey:String? = nil) async throws -> Data {
        let url=URL(string:body == nil ? "https://api.typesafe.ai/v1/models" : Self.classificationURL)!
        var r=URLRequest(url:url,timeoutInterval:12)
        let key:String
        if let trialKey {
            key = try JevKey.validated(trialKey)
        } else {
            #if PROBE
            key = fixture == nil ? try JevKey.read() : "fixture"
            #else
            key = try JevKey.read()
            #endif
        }
        r.setValue("Bearer " + key,forHTTPHeaderField:"Authorization")
        if let body { r.httpMethod="POST"; r.httpBody=body;r.setValue("application/json",forHTTPHeaderField:"Content-Type") }
        try Task.checkCancellation()
        let config = URLSessionConfiguration.ephemeral
        #if PROBE
        if let fixture {config.protocolClasses = [fixture]}
        #endif
        config.timeoutIntervalForResource = 12
        config.httpShouldSetCookies = false
        config.urlCache = nil
        let session=URLSession(configuration:config,delegate:self,delegateQueue:nil)
        defer {session.invalidateAndCancel()}
        let (bytes,res)=try await session.bytes(for:r)
        let code=(res as? HTTPURLResponse)?.statusCode ?? 0
        try Self.checkHTTP(code)
        let limit = 1_048_576
        let tooLarge = Failure("Jev の応答が上限を超えました。")
        guard res.expectedContentLength <= limit else {throw tooLarge}
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else {throw tooLarge}
            data.append(byte)
        }
        try Task.checkCancellation()
        return data
    }
    static func checkHTTP(_ code:Int) throws {
        switch code {
        case 200..<300:return
        case 401,403:throw Failure("API キーまたはモデルの利用権限を確認してください。")
        case 429:throw Failure("Jev の利用上限に達しました。時間をおいて再度お試しください。")
        case 500..<600:throw Failure("TypeSafe AI 側でエラーが発生しました（HTTP \(code)）。")
        default:throw Failure("TypeSafe API エラー（HTTP \(code)）。")
        }
    }
    func models(trialKey:String? = nil) async throws -> [String] {
        struct List:Decodable { struct Model:Decodable {let name:String};let models:[Model] }
        return try JSONDecoder().decode(List.self,from:await request(trialKey:trialKey)).models.map(\.name)
    }
    static let classificationURL = "https://api.typesafe.ai/v1/systemone"
    static func payload(model:String,text:String) throws -> Data {
        let criteria=Dictionary(uniqueKeysWithValues:TaktIntent.allCases.filter(\.jevCandidate).map{($0.rawValue,$0.title)})
        let question:[String:Any]=["type":"choice","instructions":"日本語の話し言葉から最も近いTaktの操作を一つ提案。省略、言い換え、音声認識の誤字を考慮。例：本筋に戻りたい→mainBranch、変更を並べて見たい→expandDiff、左のファイル一覧が邪魔→hideFiles。複数の命令、否定、削除、コード変更依頼、関連する候補なしは unknown。","criteria":criteria]
        return try JSONSerialization.data(withJSONObject:["model":model,"state":text,"questions":["intent":question]],options:[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes])
    }
    struct Decision:Sendable {
        let intent:TaktIntent
        let detail:String
        var explicitUnknown = false
        var suggestion:TaktIntent? = nil
    }
    static func decision(_ data:Data)throws -> Decision {
        let result = try validatedDecision(data)
        guard let receipt = JevReceipt.read(data) else {return result}
        return Decision(intent:result.intent,detail:result.detail+"\n"+receipt.summary,explicitUnknown:result.explicitUnknown,suggestion:result.suggestion)
    }
    private static func validatedDecision(_ data:Data)throws -> Decision {
        struct Result:Decodable {
            struct Answer:Decodable {let type:String;let choice:String;let confidence:Double}
            let answers:[String:Answer]
        }
        guard let answer=try JSONDecoder().decode(Result.self,from:data).answers["intent"],
              answer.type=="choice",(0...1).contains(answer.confidence),
              let value = TaktIntent(rawValue:answer.choice) else {
            return Decision(intent:.unknown,detail:"判定保留 · 応答の形式または候補が未対応です。")
        }
        guard !value.requiresLocalLines else {
            return Decision(intent:.unknown,detail:"判定保留 · 行番号はこの Mac で読み取れた場合だけ使用できます。")
        }
        guard value.jevCandidate else {
            return Decision(intent:.unknown,detail:"判定保留 · Jev から削除操作は受け付けません。")
        }
        guard value != .unknown else {
            return Decision(intent:.unknown,detail:"判定保留 · 操作を一つに絞れませんでした。",explicitUnknown:true)
        }
        let percent = String(Int((answer.confidence*100).rounded(.down)))+"%"
        guard answer.confidence >= 0.85 else {
            return Decision(intent:.unknown,detail:"判定保留 · 信頼度 "+percent+" が基準の85%未満です。",suggestion:answer.confidence >= 0.4 ? value:nil)
        }
        return Decision(intent:value,detail:"Jev · 信頼度 "+percent+" · 実行前に操作と対象を確認してください。")
    }
    static func parse(_ data:Data)throws -> TaktIntent {
        try decision(data).intent
    }
    func classify(model:String,text:String) async throws -> Decision {
        try Self.decision(await request(body:Self.payload(model:model,text:text)))
    }
}

// Rank locally so that machine names, files and screen contents stay on the Mac.
// A suggestion is never a command. The panel requires selection and confirmation.
struct OperationHints {
    var filesVisible:Bool? = nil
    var hasFile:Bool? = nil
    var inBranch:Bool? = nil
    var hasSelection:Bool? = nil
    var hasDiff:Bool? = nil

    func choices(_ input:String,model:TaktIntent? = nil)->[TaktIntent] {
        let text = OperationRequest.clean(input).filter{!"、,！？?〜～".contains($0)}
        func has(_ words:String...)->Bool {words.contains{text.contains($0)}}
        guard !text.isEmpty,!has("削除","消去","消さない","しないで","ないで","やめて","取り消","修正して","書き換え","実装して","コードを変更","直して") else {return []}
        var scores:[TaktIntent:Int]=[:]
        func add(_ intent:TaktIntent,_ score:Int) {
            guard intent.jevCandidate,!([TaktIntent.unknown,.stageReview,.commitReview,.newSession,.newSpace].contains(intent)) else {return}
            if hasFile == false && [.expandDiff,.selectHead,.selectWorktree].contains(intent) {return}
            if hasDiff == false && [.expandDiff,.nextDiffLine,.previousDiffLine].contains(intent) {return}
            if inBranch == false && [.parentBranch,.mergeReview,.mainBranch].contains(intent) {return}
            if hasSelection == false && [.pinSelection,.citeSelection].contains(intent) {return}
            scores[intent,default:0] += score
        }
        let close = has("閉じ","とじ","隠","しまっ","しまう","畳","邪魔","消して","どけて","引っ込","非表示")
        let show = has("見せ","見たい","出して","表示","開","出し","ひら","戻して") && !close
        let tree = has("ファイルツリー","ファイラ","ファイル一覧","ファイルの一覧","ディレクトリ","エクスプローラ","フォルダ一覧","ツリー","左の一覧","左側の一覧")
        let diff = has("差分","さぶん","サブン","diff","変更","変えた","変わった","違い","比較","修正箇所","直した","ビフォー","どこいじ")
        let side = has("左右","並べ","見比べ","横並び","二つ並","2つ並","大きく","拡大","全画面")
        let back = has("戻","もど","さっき","元の","前の","ひとつ前","一つ前")
        let branch = has("会話","分岐","枝","ブランチ","話","スレッド")
        let next = has("次","進ん")
        let file = has("ファイル","ソース","コード")
        if tree || (close && has("左","一覧","横の","パネル")) || (file && close) {
            if !show {add(.hideFiles,close ? 13:filesVisible == true ? 6:2)}
            if !close {add(.files,show ? 13:filesVisible == false ? 6:3)}
        }
        if file && !tree && !close {
            add(.code,5)
            if has("一覧","探","選び") {add(.files,7)}
            if has("開","探") {add(.openFile,6)}
            if back {add(.previousFile,10)}
            if next {add(.nextFile,10)}
        }
        if diff || side {
            if close {add(.closeDiff,10);add(.code,5)}
            else {
                add(.diff,8)
                add(.expandDiff,side ? 13:4)
                if next {add(.nextDiffLine,10)}
                if has("変更前","元のコード") {add(.selectHead,11)}
                if has("変更後") {add(.selectWorktree,11)}
            }
        }
        if has("本筋","メイン","本題","本線","大元","最初の話") {add(.mainBranch,13);add(.parentBranch,5)}
        if branch && back || has("一つ上","親に","ひとつ上") {add(.parentBranch,10);add(.mainBranch,6);add(.previousBranch,4)}
        if back && !branch && !diff && !file && !tree && !has("メイン","本筋","本題","設定") {
            add(.parentBranch,6);add(.previousFile,4);add(.previousBranch,4)
        }
        if has("別の話","分け","分岐","寄り道","脱線","別件","枝分かれ","横道","掘り下げ") && !back {
            add(.fork,9);add(.forkExplore,has("調べ","調査","探","掘り") ? 12:4)
            if has("別案","別の方法") {add(.forkAlternative,12)}
            if has("レビュー") {add(.forkReview,12)}
        }
        if has("合流","まとめて親","マージ") {add(.mergeReview,9)}
        if has("図","構造","仕組み","ダイアグラム","視覚") {add(.diagram,10);add(.preview,4)}
        if has("プレビュー","見た目","画面を見","完成形","動くところ","試作") {add(.preview,10);add(.diagram,3)}
        if has("設定","好み","環境設定","マイク","音声認識","文字サイズ","テーマ","色を") {add(.settings,9)}
        if has("エラー","失敗","こけた","落ちた","コケた") {add(.failedJob,9);add(.failedCommand,7)}
        if has("引用","選択","この部分","選んだ","ここを") {add(.citeSelection,8);add(.pinSelection,5);add(.showReferences,4)}
        if has("セッション") {
            if back {add(.previousSession,10)}
            if next {add(.nextSession,10)}
            if !close {add(.openSession,5)}
        }
        // Expand a semantic match into nearby alternatives, without another API call.
        if let model {
            add(model,7)
            switch model {
            case .expandDiff: add(.diff,3)
            case .diff: if hasDiff == true {add(.expandDiff,3)}
            case .mainBranch,.parentBranch: add(.mainBranch,2);add(.parentBranch,2)
            case .fork,.forkExplore,.forkAlternative,.forkReview:
                add(.fork,2);add(.forkExplore,2);add(.forkAlternative,1)
            case .preview: add(.diagram,2)
            case .diagram: add(.preview,2)
            case .failedJob: add(.failedCommand,2)
            case .failedCommand: add(.failedJob,2)
            case .openFile,.openFolder: add(.files,2)
            case .citeSelection,.pinSelection: add(.showReferences,2)
            default:break
            }
        }
        return Array(scores.keys.sorted { a,b in
            let x=scores[a,default:0],y=scores[b,default:0]
            return x == y ? a.rawValue < b.rawValue:x > y
        }.prefix(3))
    }
}

enum PanelDestination:Equatable {
    case session,takt
    var toggled:Self {self == .session ? .takt:.session}

    // Only explicit Takt mode can reach the command registry.
    func operation(_ text:String,spoken:Bool)->OperationRequest? {
        guard self == .takt else {return nil}
        return OperationRequest.parse(text,spoken:spoken)
    }
}

enum CommandTranscript:Equatable {
    case pending, review, typed, spoken
    static func state(input:String,transcript:String,busy:Bool,finalized:Bool,reviewed:Bool)->Self {
        if busy {return .pending}
        if !transcript.isEmpty && !finalized && !reviewed {return .review}
        return finalized && !input.isEmpty && input == transcript ? .spoken : .typed
    }
    var ready:Bool {self == .typed || self == .spoken}
    func parse(_ input:String)->OperationRequest {
        guard ready else {return OperationRequest(intent:.unknown)}
        return OperationRequest.parse(input,spoken:self == .spoken)
    }
}

struct OperationRequest:Equatable {
    var intent:TaktIntent
    var name = ""
    static func clean(_ input:String)->String {
        input.folding(options:[.caseInsensitive,.widthInsensitive],locale:Locale(identifier:"ja_JP"))
            .filter{!$0.isWhitespace}.trimmingCharacters(in:CharacterSet(charactersIn:"。.!！"))
    }
    static func parse(_ input:String,spoken:Bool)->Self {
        let text = clean(input)
        if NumberedSelection.edit(input) != nil {return Self(intent:.editLines,name:input)}
        if NumberedSelection.explanation(input) != nil {return Self(intent:.explainLines,name:input)}
        if NumberedSelection(input) != nil {return Self(intent:.selectLines,name:input)}
        let plain = TaktIntent.local(input)
        if plain != .unknown {
            return Self(intent:plain == .removeSpace && !spoken ? .unknown:plain)
        }
        let patterns:[(String,TaktIntent)] = [
            ("の分岐を開いて",.openBranch),("の分岐に切り替えて",.openBranch),("の枝を開いて",.openBranch),
            ("にワークスペースを追加して",.newSpace),("にワークスペースを追加",.newSpace),
            ("にセッションを追加して",.newSession),("にセッションを追加",.newSession),
            ("のワークスペースを削除して",.removeSpace),("のワークスペースを削除",.removeSpace),
            ("のセッションを削除して",.removeSession),("のセッションを削除",.removeSession),
            ("のファイルを開いて",.openFile),("ファイルを開いて",.openFile),
            ("のフォルダを開いて",.openFolder),("フォルダを開いて",.openFolder),
            ("のフォルダーを開いて",.openFolder),("フォルダーを開いて",.openFolder),
            ("のセッションを開いて",.openSession),("を開いて",.openSession),("に切り替えて",.openSession)
        ]
        for (suffix,intent) in patterns where text.hasSuffix(suffix) {
            let name = String(text.dropLast(suffix.count))
            guard !name.isEmpty,intent != .removeSpace || spoken else {return Self(intent:.unknown)}
            if suffix == "を開いて",name.contains(".") || name.contains("/") {
                return Self(intent:.openFile,name:name)
            }
            return Self(intent:intent,name:name)
        }
        return Self(intent:.unknown)
    }

    static func spokenTarget(_ text:String,in options:[Target])->String? {
        let word = clean(text)
        guard !word.isEmpty else {return nil}
        let names = options.filter{$0.names.contains{clean($0) == word}}
        if let n = ordinal(word), n > 0, n <= options.count {
            let item = options[n-1]
            return names.allSatisfy{$0.id == item.id} ? item.id : nil
        }
        return names.count == 1 ? names[0].id : nil
    }
    static func japaneseNumber(_ text:String)->Int? {
        guard !text.isEmpty,text.utf8.count <= 72 else {return nil}
        let format = NumberFormatter()
        format.locale = Locale(identifier:"ja_JP")
        format.numberStyle = .spellOut
        guard let value = format.number(from:text),format.string(from:value) == text else {return nil}
        return value.intValue
    }
    private static func ordinal(_ word:String)->Int? {
        let number = word.hasSuffix("番目") ? String(word.dropLast(2)) :
            word.hasSuffix("番") ? String(word.dropLast()) : word
        var ordinal = Int(number).flatMap{ String($0) == number ? $0 : nil }
        if number != word && !number.isEmpty && number.allSatisfy({ "一二三四五六七八九十百千".contains($0) }) {
            ordinal = Self.japaneseNumber(number)
        }
        return ordinal
    }
    static func mergeTargets(_ messages:[Message])->[Target] {
        messages.map { Target(id:$0.id,label:$0.speaker+" · "+String($0.body.prefix(90)),names:[],current:false) }
    }
    static func spokenMessages(_ input:String,in options:[Target])->Set<String>? {
        guard input.utf8.count <= 2048 else {return nil}
        let words = clean(input).replacingOccurrences(of:"、",with:"と").replacingOccurrences(of:",",with:"と")
        var result = Set<String>()
        for part in words.components(separatedBy:"と") {
            let ends = part.components(separatedBy:"から")
            guard ends.count <= 2,let first = ordinal(ends[0]),first > 0,first <= options.count else {return nil}
            var last = first
            if ends.count == 2 {
                let end = ends[1]
                guard let value = ordinal(end.hasSuffix("まで") ? String(end.dropLast(2)):end),
                      value >= first,value <= options.count else {return nil}
                last = value
            }
            for index in first...last {
                guard result.insert(options[index-1].id).inserted else {return nil}
            }
        }
        return result.isEmpty ? nil:result
    }
    struct Target:Identifiable,Equatable {
        let id,label:String
        let names:[String]
        let current:Bool
    }
    struct TreeItem {
        let path:String
        let file:Bool
        let scope:ReferenceScope
        var id:String {
            [scope.session,scope.branch,scope.host,scope.root,scope.rexSession,scope.block,file ? "file":"folder",path].joined(separator:"\0")
        }
        var option:Target {
            let leaf = (path as NSString).lastPathComponent
            var names = [path,leaf,path.replacingOccurrences(of:"/",with:"の")]
            if file {
                names.append((leaf as NSString).deletingPathExtension)
                names.append(leaf.replacingOccurrences(of:".",with:"ドット"))
            }
            return Target(id:id,label:path,names:names,current:false)
        }
    }
    var needsTarget:Bool {intent.forkPurpose != nil || [.openFile,.openFolder,.mergeSource,.openBranch,.newSpace,.openSession,.newSession,.removeSession,.removeSpace].contains(intent)}
    func targets(_ library:Library,hosts:[RexHost],history:History = History(),tree:[TreeItem] = [])->[Target] {
        guard needsTarget else {return []}
        if intent == .openFile || intent == .openFolder {
            return tree.filter{$0.file == (intent == .openFile)}.map(\.option).filter { option in
                name.isEmpty || option.names.contains{Self.clean($0) == name}
            }
        }
        var options:[Target] = []
        if intent.forkPurpose != nil {
            guard let branch = history.current else {return []}
            return history.messages.suffix(20).reversed().enumerated().map { index,item in
                let snippet = String(item.body.prefix(56)).components(separatedBy:.newlines).joined(separator:" ")
                let position = index == 0 ? "最新" : String(index)+"件前"
                return Target(id:branch.id+"/"+item.id,label:position+" · "+item.role+" · "+snippet,names:[],current:index == 0)
            }
        }
        if intent == .mergeSource {
            return history.messages.reversed().filter{$0.role == "merge"}.enumerated().map { index,item in
                let label = index == 0 ? "最新の合流" : String(index)+"件前の合流"
                let snippet = String(item.body.prefix(56)).components(separatedBy:.newlines).joined(separator:" ")
                return Target(id:item.id,label:label+" · "+snippet,names:[],current:index == 0)
            }
        }
        if intent == .openBranch {
            for (i,node) in history.orderedBranches().map({$0.0}).enumerated() where !node.parent.isEmpty {
                let parent = history.branches.first{$0.id == node.parent}?.title ?? "メイン"
                options.append(Target(id:node.id,label:node.title+"  /  "+parent+"  ·  "+String(i),
                                      names:[node.title,parent+"の"+node.title],current:node.id == history.current?.id))
            }
        } else if intent == .newSpace {
            options.append(Target(id:"local",label:"この Mac",names:["このMac","ローカル"],current:true))
            for host in hosts where host.usable {
                options.append(Target(id:"remote:"+host.id,label:"Remote · "+host.label,names:[host.label],current:false))
            }
        } else {
            for space in library.spaces where !space.deleted {
                let machine = space.remote?.label ?? "この Mac"
                let location = space.remote == nil ? machine+" · "+space.path : space.display
                if intent == .openSession || intent == .removeSession {
                    let children = library.children(space.id)
                    let labels = library.sessionLabels(space.id)
                    for item in children {
                        options.append(Target(id:item.id,label:(labels[item.id] ?? item.title)+"  /  "+location,
                            names:[item.title,space.name+"の"+item.title,machine+"の"+space.name+"の"+item.title],
                            current:library.current?.id == item.id))
                    }
                } else {
                    options.append(Target(id:space.id,label:location,names:[space.name,machine+"の"+space.name],current:space.id == library.current?.space))
                }
            }
        }
        return options.filter{option in name.isEmpty || option.names.contains{Self.clean($0)==name}}
    }
    // Jev only classifies the operation. It cannot identify a local object.
    func resolvedTarget(_ targets:[Target],parsed:Self,input:String,selection:String)->String {
        if !selection.isEmpty {
            return targets.contains{$0.id == selection} ? selection : ""
        }
        guard input.isEmpty || self == parsed else {return ""}
        return preferred(targets)
    }
    func preferred(_ targets:[Target])->String {
        if targets.count == 1 {return targets[0].id}
        if !name.isEmpty || intent == .openSession || intent == .openBranch {return ""}
        return targets.first(where:{$0.current})?.id ?? ""
    }
}

struct JevSample:Identifiable,Sendable {
    let text:String
    var expected:TaktIntent? = nil
    var localTitle:String {
        let request = OperationRequest.parse(text,spoken:false)
        return request.intent == .unknown ? "判定保留" : request.intent.title
    }
    var valid:Bool { !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && text.count <= 500 }
    var id:String {text}
    static let examples = [
        Self(text:"変更箇所の差分を表示して",expected:.diff),
        Self(text:"メインの会話に戻りたい",expected:.mainBranch),
        Self(text:"例のあれをお願い",expected:.unknown)
    ]
    func outcome(_ data:Data)throws -> String {
        let decision = try JevClient.decision(data)
        let result = decision.intent
        if result == .unknown {
            return decision.detail + (expected == .unknown && decision.explicitUnknown ? "（想定どおり保留）":"")
        }
        guard let expected else {return result.title+"（実行なし） · "+decision.detail}
        let label = expected == result ? "想定と一致":"想定と異なります"
        return label+" · "+result.title+"（実行なし）"+(JevReceipt.read(data).map{"\n"+$0.summary} ?? "")
    }
    func check(model:String,send:@Sendable (Data) async throws -> Data)async throws -> String {
        guard !model.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {throw Failure("モデルを選んでください。")}
        guard valid else {throw Failure("テスト文は1〜500文字で入力してください。")}
        let request = try JevClient.payload(model:model,text:text)
        return try outcome(await send(request))
    }
}
