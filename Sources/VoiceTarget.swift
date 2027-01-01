import Foundation
import CryptoKit

struct VoiceTarget:Equatable {
    let session,branch,head,agent,file,quote:String
    var draft:String
    var scope:ReferenceScope
    let tray:ContextTray
    var readerRevision:UUID? = nil
    static func == (lhs:Self,rhs:Self) -> Bool {
        lhs.scope == rhs.scope && lhs.session == rhs.session && lhs.branch == rhs.branch &&
        lhs.head == rhs.head && lhs.agent == rhs.agent && lhs.readerRevision == rhs.readerRevision &&
        lhs.file.utf8.elementsEqual(rhs.file.utf8) && lhs.draft.utf8.elementsEqual(rhs.draft.utf8) &&
        lhs.quote.utf8.elementsEqual(rhs.quote.utf8) && lhs.tray == rhs.tray
    }
    func appending(_ speech:String,to current:VoiceTarget) throws -> String {
        guard current == self else {throw Failure("録音開始時の宛先または入力が変わりました。")}
        let text = speech.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty else {return draft}
        return draft.isEmpty ? text : draft+"\n"+text
    }
}

enum RequestPreset:Equatable {
    case standard, selectedEdit, unresolvedEdit, visual, previousVisual, forkVisual, mergePlan, mergeVisual

    private static let selectionPhrases:Set<String> = ["ここだけ修正","ここだけ修正して","ここだけ修正してください","ここだけ直して","ここだけ直してください",
             "この部分だけ修正して","この選択範囲だけ修正して"]
    private static func normalized(_ draft:String)->String {
        draft.trimmingCharacters(in:.whitespacesAndNewlines)
            .trimmingCharacters(in:CharacterSet(charactersIn:"。！!"))
            .filter{!$0.isWhitespace}
    }
    private static let latestMergePhrases:[String:Self] = [
        "最新の合流を実装して":.mergePlan,"最新の合流を図にして":.mergeVisual
    ]
    static func requestsLatestMerge(_ draft:String)->Bool {latestMergePhrases[normalized(draft)] != nil}
    static func requiresSelection(_ draft:String)->Bool {
        !draft.contains(where:{$0.isNewline}) && selectionPhrases.contains(NumberedSelection.editText(draft))
    }
    private static func ambiguousEdit(_ draft:String)->Bool {
        // A second clause, correction or invalid range must never unlock file-wide editing.
        let text = NumberedSelection.editText(draft)
        if text.contains("行") && (text.contains("だけ修正") || text.contains("だけ直し")) {return true}
        return draft.split(whereSeparator:{$0.isNewline}).flatMap {
            NumberedSelection.editText(String($0)).split(whereSeparator:{"、。.!！;；".contains($0)})
        }.contains {
            requiresSelection(String($0)) || NumberedSelection.edit(String($0)) != nil
        }
    }
    static func simpleDiagram(_ draft:String)->Bool {
        ["図にして","図にしてください","図解して","図解してください","図で説明して","図で説明してください"].contains(normalized(draft))
    }
    static func requestsLineDiagram(_ draft:String)->Bool {
        guard let last = draft.trimmingCharacters(in:.whitespacesAndNewlines).split(whereSeparator:{$0.isNewline}).last else {return false}
        return NumberedSelection.diagram(String(last)) != nil
    }
    static func resolve(draft:String,sources:[QuoteSource],canEdit:Bool) -> Self {
        if let lines = NumberedSelection.edit(draft) {
            guard canEdit,sources.count == 1,lines.matchesEdit(sources[0]),
                  EditScope(sources).targets.count == 1 else {return .unresolvedEdit}
            return .selectedEdit
        }
        if requiresSelection(draft) {
            guard canEdit,sources.count == 1,sources[0].selectedLines?.isEmpty == false,
                  EditScope(sources).targets.count == 1 else {return .unresolvedEdit}
            return .selectedEdit
        }
        if ambiguousEdit(draft) {return .unresolvedEdit}
        if simpleDiagram(draft) || requestsLineDiagram(draft) {return .visual}
        if let preset = latestMergePhrases[normalized(draft)] {return preset}
        switch normalized(draft) {
        case "合流した案を実装して","合流した案を実装してください","合流した内容を実装して","直前の合流を実装して":return .mergePlan
        case "合流した案を図にして","合流した内容を図にして","直前の合流を図にして":return .mergeVisual
        case "分岐元を図にして","分岐元を図にしてください","分岐元を図解して":return .forkVisual
        case "直前の回答を図にして","直前の回答を図にしてください","前の回答を図にして","直前の回答を図解して":
            return .previousVisual
        case "プレビューを作って","プレビューを作ってください":
            return .visual
        default:
            return .standard
        }
    }
}

struct CodeQuote {
    static func selectedLines(text:String,range:Range<String.Index>) -> Set<Int> {
        let excerpt = text[range].prefix(4000)
        guard !excerpt.isEmpty else {return []}
        let first = 1 + text[..<range.lowerBound].lazy.filter(\.isNewline).count
        return Set(first...(first + excerpt.dropLast().lazy.filter(\.isNewline).count))
    }
    static func make(path:String,text:String,range:Range<String.Index>,diff:Bool) -> String {
        let excerpt = text[range]
        let before = text[..<range.lowerBound]
        let start = before.reduce(1){$1.isNewline ? $0+1:$0}
        let end = start + excerpt.prefix(4000).dropLast().filter(\.isNewline).count
        let lines = start == end ? String(start) : "\(start)–\(end)"
        let kind = diff ? "Diff 表示" : "コード"
        return path+" ["+kind+" "+lines+" 行目]\n"+String(excerpt.prefix(4000))+(excerpt.count > 4000 ? "\n…（抜粋）":"")
    }
}

struct ContextTray:Equatable {
    struct Item:Equatable {
        let text:String
        var pinned:Bool
        var source:QuoteSource?
        var preview:PreviewReference?
    }
    enum Action {case pin(Int), remove(Int), clearTemporary}
    private(set) var items:[Item] = []
    var text:String {items.map(\.text).joined(separator:"\n\n")}
    var requestSources:[QuoteSource] {
        items.compactMap { item in
            guard var source = item.source else {return nil}
            // Older drafts kept all line numbers even when only an excerpt was displayed.
            if source.diff && item.text.contains("\n…（抜粋）") {source.selectedLines = []}
            return source
        }
    }
    mutating func add(_ text:String,pinned:Bool = false,source:QuoteSource? = nil,preview:PreviewReference? = nil) {
        guard !text.isEmpty else {return}
        if let index = items.firstIndex(where:{$0.text.utf8.elementsEqual(text.utf8)}) {
            if let source {items[index].source = source}
            if let preview {items[index].preview = preview}
            if pinned {items[index].pinned = true}
            return
        }
        items.append(Item(text:text,pinned:pinned,source:source,preview:preview))
    }
    func outdated(for source:QuoteSource)->[Int] {
        items.indices.filter { index in
            guard let old = items[index].source else {return false}
            return old.diff == source.diff && old.path.utf8.elementsEqual(source.path.utf8) && old.digest != source.digest
        }
    }
    mutating func replaceOutdated(with selection:Item) throws {
        guard let source = selection.source,source.selectedLines != nil,!selection.text.isEmpty else {
            throw Failure("コードか Diff の範囲を選んでください。")
        }
        let matches = outdated(for:source)
        guard matches.count == 1,let index = matches.first else {
            throw Failure("古い引用を1件に絞れません。引用一覧を確認してください。")
        }
        guard !items.indices.contains(where:{$0 != index && items[$0].text.utf8.elementsEqual(selection.text.utf8)}) else {
            throw Failure("同じ内容が既にあります。引用一覧を確認してください。")
        }
        var updated = selection
        updated.pinned = items[index].pinned
        items[index] = updated
    }
    func selectedIndex(_ text:String?) -> Int? {
        if let text,let i = items.firstIndex(where:{$0.text.utf8.elementsEqual(text.utf8)}) {return i}
        return items.indices.last
    }
    mutating func consume() {items.removeAll{!$0.pinned}}
    mutating func apply(_ action:Action) {
        switch action {
        case .pin(let i):if items.indices.contains(i) {items[i].pinned.toggle()}
        case .remove(let i):if items.indices.contains(i) {items.remove(at:i)}
        case .clearTemporary:consume()
        }
    }
}

struct QuoteSource:Codable,Hashable,Sendable {
    let path:String
    let diff:Bool
    let digest:Data
    fileprivate(set) var selectedLines:Set<Int>?
    var allowsProposal:Bool {selectedLines.map{!$0.isEmpty} ?? !diff}
    init(path:String,diff:Bool,content:String,selectedLines:Set<Int>? = nil) {
        self.selectedLines = selectedLines
        self.path = path
        self.diff = diff
        digest = Data(SHA256.hash(data:Data(content.utf8)))
    }
    func file(in root:URL) throws -> URL {
        let parts = path.components(separatedBy:"/")
        guard !parts.contains(where:{$0.isEmpty || $0.hasPrefix(".")}),
              path.rangeOfCharacter(from:.controlCharacters) == nil else {throw Failure("引用元のパスが不正です。")}
        return root.appendingPathComponent(path)
    }
    func matches(_ content:String)->Bool {
        digest == Data(SHA256.hash(data:Data(content.utf8)))
    }
}

struct SourceWarning:Sendable {
    let source:QuoteSource
    let readable:Bool
    var label:String {
        (source.diff ? "Diff · ":"コード · ")+source.path+(readable ? "（変更あり）":"（削除または読み取り不可）")
    }
}

extension Rex {
    func checkSources(_ sources:[QuoteSource],root:URL,remote:RemoteFolder?,session:String,host:String) throws -> [String] {
        try sourceWarnings(sources,root:root,remote:remote,session:session,host:host).map(\.label)
    }
    func sourceWarnings(_ sources:[QuoteSource],root:URL,remote:RemoteFolder?,session:String,host:String) throws -> [SourceWarning] {
        guard !sources.isEmpty else {return []}
        let snapshot = try remote.map{try connectRemote($0)} ?? connect()
        guard snapshot.host == host,snapshot.session == session,remote == nil || remote?.path == root.path else {
            throw Failure("Takt Server の接続先が変わりました。再接続してください。")
        }
        var warnings = [SourceWarning](), checked = Set<QuoteSource>()
        for source in sources where checked.insert(source).inserted {
            try Task.checkCancellation()
            let file = try source.file(in:root)
            do {
                let current:String
                if let remote {
                    current = try remoteRead(file,folder:remote,session:session,diff:source.diff)
                } else if source.diff {
                    current = try diff(file,root:root,session:session)
                } else {
                    current = try text(file,root:root)
                }
                if !source.matches(current) {warnings.append(.init(source:source,readable:true))}
            } catch {
                try Task.checkCancellation()
                warnings.append(.init(source:source,readable:false))
            }
        }
        return warnings
    }
}

enum CommandHold {
    static let right:UInt16 = 54
    static let delay:Duration = .milliseconds(200)
    case idle, waiting, active
    mutating func press(key:UInt16,alone:Bool) -> Bool {
        guard self == .idle,key == Self.right,alone else {return false}
        self = .waiting
        return true
    }
    mutating func elapsed(ready:Bool) -> Bool {
        guard self == .waiting else {return false}
        self = ready ? .active:.idle
        return ready
    }
    mutating func reset() -> Bool {
        defer {self = .idle}
        return self == .active
    }
}

struct HoldKey {
    static let preference = "voice.holdKey"
    static let togglePreference = "voice.toggleRecordingKey"
    static let keys:[Int:UInt16] = [13:105,14:107,15:113,16:106,17:64,18:79,19:80]
    enum Action {case pass,consume,start,finish,cancel}
    private(set) var pressed:UInt16?
    private var toggling = false
    mutating func event(key:UInt16,down:Bool,repeated:Bool,configured:Int,ready:Bool,toggle:Bool = false,plain:Bool = true)->Action {
        if let pressed {
            guard key == pressed else {return .pass}
            if toggling {
                guard down,!repeated,plain else {return .consume}
            } else if down {return .consume}
            self.pressed = nil
            return .finish
        }
        guard down,!repeated,ready,plain,Self.keys[configured] == key else {return .pass}
        pressed = key
        toggling = toggle
        return .start
    }
    mutating func interrupt()->Action {
        guard pressed != nil else {return .pass}
        pressed = nil
        return .cancel
    }
}

struct ReferenceScope:Equatable {
    let session,branch,host,root:String
    var rexSession = ""
    var block = ""
    static func == (lhs:Self,rhs:Self) -> Bool {
        lhs.session == rhs.session && lhs.branch == rhs.branch && lhs.host.utf8.elementsEqual(rhs.host.utf8) &&
        lhs.root.utf8.elementsEqual(rhs.root.utf8) && lhs.rexSession.utf8.elementsEqual(rhs.rexSession.utf8) &&
        lhs.block.utf8.elementsEqual(rhs.block.utf8)
    }
}

struct RecentReferences {
    typealias Item = ContextTray.Item
    private var scope:ReferenceScope?
    private var items:[Item] = []

    mutating func remember(_ item:Item,in current:ReferenceScope) {
        if current != scope {items = [];scope = current}
        guard !item.text.isEmpty else {return}
        items.removeAll{$0 == item}
        items.insert(item,at:0)
        items = Array(items.prefix(5))
    }

    func capture(in current:ReferenceScope,selection:Item?,tray:ContextTray,terminal:Item? = nil,files:FileReferences? = nil,diagram:Bool = false,preview:Bool = false)->SpokenReferences {
        SpokenReferences(scope:current,selection:selection,terminal:terminal,tray:tray,
                         recent:scope == current ? items:[],files:files,diagram:diagram,preview:preview)
    }
}

struct SpokenReferences {
    typealias Item = ContextTray.Item
    let scope:ReferenceScope
    let selection:Item?
    let terminal:Item?
    let tray:ContextTray
    let recent:[Item]
    let files:FileReferences?
    let diagram:Bool
    let preview:Bool

    func fileRequest(_ speech:String,current:FileReferences?) throws -> FileQuoteMode? {
        guard let files else {return nil}
        guard let current,files.paths.count == current.paths.count,
              zip(files.paths,current.paths).allSatisfy({$0.utf8.elementsEqual($1.utf8)}) else {
            throw Failure("録音開始時のファイル選択が変わりました。選び直してください。")
        }
        let text = speech.lowercased().filter{!$0.isWhitespace && !$0.isPunctuation}
        guard ["このファイル","これらのファイル","選んだファイル","選択したファイル","選択中のファイル","選択ファイル","選んだすべてのファイル"].contains(where:text.contains),
              !["さっき","先ほど","さきほど","このログ","このエラー"].contains(where:text.contains) else {return nil}
        let diff = ["差分","diff","ディフ"].contains(where:text.contains)
        let code = ["中身","本文","全文","コード","内容"].contains(where:text.contains)
        let paths = ["パス","ファイル名"].contains(where:text.contains)
        guard code || diff || paths else {return nil}
        guard !files.paths.isEmpty else {throw Failure("ファイルを選択してから話してください。")}
        if [code,diff,paths].filter({$0}).count != 1 ||
            ["ない","なく","ずに","以外","不要","やめ","除い","ません"].contains(where:text.contains) {
            return .paths
        }
        return diff ? .diff : code ? .code : .paths
    }

    func candidates(_ speech:String)->[Item]? {
        if RequestPreset.requiresSelection(speech) {return selection.map{[$0]} ?? []}
        let previous = speech.contains("さっき") || speech.contains("先ほど") || speech.contains("さきほど")
        let log = ["このログ","このエラー","この実行結果","ターミナルの選択"].contains{speech.contains($0)}
        let diagramRequest = ["この図解","このノード","この分岐条件","この処理の前後"].contains(where:speech.contains)
        let previewRequest = ["このプレビュー","この余白","囲んだ範囲","このボタン","この領域"].contains(where:speech.contains)
        if previewRequest && !previous && !log {
            return preview ? selection.map{[$0]} ?? [] : []
        }
        if diagramRequest && !previous && !log {
            return diagram ? selection.map{[$0]} ?? [] : []
        }
        let here = log || ["これらのファイル","このファイル一覧","ここを","ここだけ","ここの","これを","この部分","この選択","この箇所","この範囲"].contains{speech.contains($0)}
        guard previous || here else {return nil}
        if (diagram || preview) && selection == nil && !previous && !log {return []}
        var options = [Item]()
        if here {
            if !log,let selection {options.append(selection)}
            if let terminal {options.append(terminal)}
            if options.isEmpty && !previous && !log {options = tray.items}
        }
        if previous {
            for item in recent where !options.contains(item) {options.append(item)}
        }
        return options
    }
}

struct MessageExcerpt:Identifiable {
    let id,role,text:String
    var partialRun:String? = nil
    init?(question:String,run:RunRecord) {
        guard ["cancelled","unknown","unresolved"].contains(run.outcome),
              Harness(rawValue:run.agent) != nil,!run.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return nil}
        id = question
        role = run.agent+" · 未確定の回答"
        text = run.draft
        partialRun = run.id
    }
    init(_ message:Message) {
        id = message.id
        role = message.role
        text = Harness(rawValue:role) == nil ? message.body:VisualReply(message.body).text
    }

    func quote(_ range:Range<String.Index>?)->ContextTray.Item? {
        let selected = range ?? text.startIndex..<text.endIndex
        let body = text[selected]
        guard !body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return nil}
        let start = text[..<selected.lowerBound].count+1
        let length = min(body.count,4000)
        let span = "\(start)–\(start+length-1) 文字目"
        let title = "会話 [\(role) · \(span) · \(id)]"
        let suffix = body.count > length ? "\n…（抜粋）":""
        return .init(text:title+"\n"+String(body.prefix(length))+suffix,pinned:false)
    }
}

extension Artifact {
    func quoteNode(_ nodeID:String,message:String)->ContextTray.Item? {
        guard let node = content.nodes.first(where:{$0.id == nodeID}),!message.isEmpty else {return nil}
        let kind = page == 2 ? "図解":"Preview"
        let heading = "\(kind)「\(title)」 [発言 \(message) · \(id) · 要素 \(node.id)]"
        var lines = [heading,node.label]
        if let style = node.style {lines.append("種類 · "+style)}
        if let file = node.file {lines.append(file+" · "+String(node.line ?? 1)+" 行目")}
        return .init(text:lines.joined(separator:"\n"),pinned:false)
    }
}

struct FileReferences:Equatable {
    private(set) var paths:[String] = []
    func contains(_ path:String)->Bool {paths.contains{$0.utf8.elementsEqual(path.utf8)}}
    mutating func toggle(_ path:String) throws {
        guard WorkspacePath.allows(path) else {throw Failure("このパスは引用できません。")}
        if let i = paths.firstIndex(where:{$0.utf8.elementsEqual(path.utf8)}) {
            paths.remove(at:i)
        } else {
            guard paths.count < 50,paths.reduce(path.utf8.count,{$0+$1.utf8.count}) <= 8000 else {
                throw Failure("パスの引用は50件、合計8,000バイトまでです。")
            }
            paths.append(path)
        }
    }
    var item:ContextTray.Item? {
        guard !paths.isEmpty else {return nil}
        let lines = paths.map{"• "+$0}.joined(separator:"\n")
        return .init(text:"ファイル [相対パスのみ · \(paths.count)件]\n"+lines,pinned:false)
    }
}

enum BranchSpeech {
    case title, reference, conclusion, visualComment
    var heading:String {
        switch self {
        case .title:"分岐名を音声入力"
        case .reference:"参照の表示名を音声入力"
        case .conclusion:"合流する内容を音声入力"
        case .visualComment:"修正コメントを音声入力"
        }
    }
    var allowsAppend:Bool {self == .conclusion || self == .visualComment}

    func draft(_ transcript:String,finalized:Bool,appendTo original:String? = nil)->String? {
        let part = transcript.trimmingCharacters(in:.whitespacesAndNewlines)
        guard finalized,!part.isEmpty,!part.contains("\0") else {return nil}
        switch self {
        case .title,.reference:
            guard original == nil,part.count <= 500 else {return nil}
            return part.components(separatedBy:.newlines).joined(separator:" ")
        case .visualComment:
            let base = original ?? ""
            let value = base + (base.isEmpty || base.hasSuffix("\n") ? "" : "\n") + part
            return value.utf8.count <= 16000 ? value:nil
        case .conclusion:
            guard let original,!original.isEmpty else {return part}
            return original + (original.hasSuffix("\n") ? "" : "\n") + part
        }
    }
}

enum FileQuoteMode:String,CaseIterable,Sendable,Identifiable {
    var id:String {rawValue}
    case paths = "パスのみ", code = "コード全文", diff = "Diff"
}

extension Rex {
    func fileQuotes(_ files:FileReferences,mode:FileQuoteMode,root:URL,remote:RemoteFolder?,expected:Snapshot) throws -> [ContextTray.Item] {
        guard mode != .paths else {return files.item.map{[$0]} ?? []}
        guard (1...10).contains(files.paths.count) else {throw Failure("本文の引用は1〜10ファイルまでです。")}
        func verify() throws {
            try Task.checkCancellation()
            let current = try remote.map{try connectRemote($0)} ?? connect()
            guard current.sameTerminal(as:expected),remote == nil || remote?.path.utf8.elementsEqual(root.path.utf8) == true
            else {throw Failure("Takt Server の接続先が変わりました。選び直してください。")}
        }
        try verify()
        var items = [ContextTray.Item]()
        var bytes = 0
        for path in files.paths {
            try Task.checkCancellation()
            guard WorkspacePath.allows(path) else {throw Failure("引用できないパスです。")}
            let file = root.appendingPathComponent(path)
            let body:String
            do {
                if let remote {body = try remoteRead(file,folder:remote,session:expected.session,diff:mode == .diff)}
                else if mode == .diff {body = try diff(file,root:root,session:expected.session)}
                else {body = try text(file,root:root)}
            } catch {throw Failure(path+" を読み取れません。選択を見直してください。")}
            let quote = path+" ["+mode.rawValue+"]\n"+body
            bytes += quote.utf8.count
            guard bytes <= 80000 else {throw Failure("合計80 KBを超えました。ファイル数を減らすか、必要な範囲を引用してください。")}
            items.append(.init(text:quote,pinned:false,source:QuoteSource(path:path,diff:mode == .diff,content:body)))
        }
        try verify()
        return items
    }
}

// A command sheet can reappear after target selection or a permission prompt.
struct CommandRecordingLaunch {
    private var consumed = false
    mutating func take(requested:Bool,active:Bool,empty:Bool,busy:Bool)->Bool {
        guard !consumed else {return false}
        consumed = true
        return requested && active && empty && !busy
    }
}
