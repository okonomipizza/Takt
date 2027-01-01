import Foundation

struct PatchRow {
    struct Line {
        let number: Int
        let text: String
        let patchLine:Int
    }
    let left: Line?
    let right: Line?
    let changed: Bool
    let header: String?

    static func parse(_ patch: String) -> [PatchRow] {
        var rows = [PatchRow]()
        var removed = [Line](), added = [Line]()
        var old = 0, new = 0, active = false
        func flush() {
            for i in 0..<max(removed.count, added.count) {
                rows.append(Self(left:i < removed.count ? removed[i] : nil,
                                 right:i < added.count ? added[i] : nil, changed:true, header:nil))
            }
            removed.removeAll()
            added.removeAll()
        }
        for (index,line) in patch.components(separatedBy:"\n").enumerated() {
            if line.hasPrefix("@@ ") {
                flush()
                let parts = line.split(separator:" ")
                guard parts.count >= 4, parts[3] == "@@",
                      let a = Int(parts[1].dropFirst().prefix(while:{$0.isNumber})),
                      let b = Int(parts[2].dropFirst().prefix(while:{$0.isNumber})),
                      (0...Int(Int32.max)).contains(a), (0...Int(Int32.max)).contains(b) else {return []}
                old = a
                new = b
                active = true
                rows.append(Self(left:nil,right:nil,changed:false,header:line))
                continue
            }
            guard active else {continue}
            let body = String(line.dropFirst())
            switch line.first {
            case "-": removed.append(Line(number:old,text:body,patchLine:index)); old += 1
            case "+": added.append(Line(number:new,text:body,patchLine:index)); new += 1
            case " ":
                flush()
                rows.append(Self(left:Line(number:old,text:body,patchLine:index),right:Line(number:new,text:body,patchLine:index),changed:false,header:nil))
                old += 1
                new += 1
            case "\\":
                if !added.isEmpty { added.append(Line(number:new-1,text:line,patchLine:index)) }
                else if !removed.isEmpty { removed.append(Line(number:old-1,text:line,patchLine:index)) }
            default: break
            }
        }
        flush()
        return rows
    }
}

struct PatchSelection:Codable,Equatable,Sendable {
    let right:Bool
    let anchor:Int
    var end:Int
    var range:ClosedRange<Int> { min(anchor,end)...max(anchor,end) }

    static func navigate(_ intent:TaktIntent,from prior:Self?,rows:[PatchRow]) throws -> Self {
        let extending = intent == .extendDiffUp || intent == .extendDiffDown
        let side = intent == .selectHead || intent == .selectWorktree
        let step = intent == .previousDiffLine || intent == .extendDiffUp ? -1 : 1
        let right = side ? intent == .selectWorktree : prior?.right ?? true
        if let prior, !rows.indices.contains(prior.end) || !rows.indices.contains(prior.anchor) {
            throw Failure("差分が変わりました。行を選び直してください。")
        }
        if side,let prior {
            let first = rows[prior.range].firstIndex {right ? $0.right != nil : $0.left != nil}
            let last = rows[prior.range].lastIndex {right ? $0.right != nil : $0.left != nil}
            guard let first,let last else {throw Failure("選択した範囲に対応する行がありません。")}
            return Self(right:right,anchor:prior.anchor <= prior.end ? first:last,end:prior.anchor <= prior.end ? last:first)
        }
        var i = (prior?.end ?? (step > 0 ? -1 : rows.count)) + step
        while rows.indices.contains(i) {
            let row = rows[i]
            if row.header != nil {
                if extending && prior != nil {throw Failure("省略された行をまたいで選択できません。")}
            } else if right ? row.right != nil : row.left != nil {
                return Self(right:right,anchor:extending ? prior?.anchor ?? i : i,end:i)
            } else if !extending && !side {
                return Self(right:!right,anchor:i,end:i)
            }
            i += step
        }
        throw Failure("この方向に選択できる行がありません。")
    }

    static func clicked(_ index:Int,right:Bool,extending:Bool,from prior:Self?)->Self {
        let start = extending && prior?.right == right ? prior?.anchor ?? index : index
        return Self(right:right,anchor:start,end:index)
    }

    func excerpt(path:String,rows:[PatchRow]) -> String? {
        splitRows(path:path,rows:rows)?.text
    }

    func splitRows(path:String,rows:[PatchRow])->(text:String,lines:Set<Int>)? {
        guard rows.indices.contains(anchor),rows.indices.contains(end) else {return nil}
        let slice = rows[range]
        guard !slice.contains(where:{$0.header != nil}) else {return nil}
        let lines = slice.compactMap {right ? $0.right : $0.left}
        guard !lines.isEmpty else {return nil}
        return Self.paired(path:path,selection:right ? "作業ツリー":"HEAD",slice:slice)
    }

    private static func paired(path:String,selection:String,slice:ArraySlice<PatchRow>)->(text:String,lines:Set<Int>) {
        var truncated = false
        func side(_ name:String,_ lines:[PatchRow.Line])->String {
            guard let first = lines.first,let last = lines.last else {return name+" · 対応行なし"}
            let contiguous = zip(lines,lines.dropFirst()).allSatisfy{$1.number <= $0.number+1}
            let numbers = !contiguous ? "選択部分":first.number == last.number ? String(first.number) : "\(first.number)–\(last.number)"
            let body = lines.map{contiguous ? $0.text:"\($0.number)  "+$0.text}.joined(separator:"\n")
            if body.count > 2000 {truncated = true}
            return name+" "+numbers+(contiguous ? " 行目\n":"\n")+String(body.prefix(2000))+(body.count > 2000 ? "\n…（抜粋）":"")
        }
        let text = [path+" [Diff 選択 · "+selection+"]",
                side("変更前 HEAD",slice.compactMap(\.left)),
                side("変更後 作業ツリー",slice.compactMap(\.right))].joined(separator:"\n")
        if truncated {
            return (text+"\n読み取り専用 · 変更前後がそれぞれ2,000文字以内に収まるように選択してください。",[])
        }
        return (text,Set(slice.compactMap{$0.right?.number}))
    }

    static func unified(path:String,text:String,range:Range<String.Index>,rows:[PatchRow])->String? {
        unifiedRows(path:path,text:text,range:range,rows:rows)?.text
    }

    static func unifiedRows(path:String,text:String,range:Range<String.Index>,rows:[PatchRow])->(text:String,lines:Set<Int>)? {
        guard !range.isEmpty else {return nil}
        let start = text[..<range.lowerBound].filter(\.isNewline).count
        let end = start + text[range].dropLast().filter(\.isNewline).count
        let selected = start...end
        var matched = [PatchRow]()
        var left = false,right = false
        var crossedHeader = false
        for row in rows {
            if row.header != nil && !matched.isEmpty {crossedHeader = true}
            let old = row.left.map{selected.contains($0.patchLine)} ?? false
            let new = row.right.map{selected.contains($0.patchLine)} ?? false
            if old || new {
                guard !crossedHeader else {return nil}
                matched.append(row)
                left = left || old
                right = right || new
            }
        }
        guard !matched.isEmpty else {return nil}
        let slice = matched[...]
        let origin = left && right ? "両側":left ? "HEAD":"作業ツリー"
        let span = start == end ? String(start+1):"\(start+1)–\(end+1)"
        return paired(path:path,selection:origin+" · 表示 "+span+" 行目",slice:slice)
    }
}

struct LineIndex {
    let starts:[Int]
    let length:Int
    init(_ text:String) {
        let source = text as NSString
        length = source.length
        var offsets = [Int]()
        var offset = 0
        while offset < source.length {
            offsets.append(offset)
            offset = NSMaxRange(source.lineRange(for:NSRange(location:offset,length:0)))
        }
        starts = offsets
    }
    func line(at offset:Int) -> Int {
        var low = 0, high = starts.count
        while low < high {
            let mid = low + (high-low)/2
            if starts[mid] <= offset {low = mid+1} else {high = mid}
        }
        return max(0,low-1)
    }
    func selection(_ anchor:Int,_ end:Int) -> NSRange? {
        guard starts.indices.contains(anchor),starts.indices.contains(end) else {return nil}
        let first = starts[min(anchor,end)], next = max(anchor,end)+1
        return NSRange(location:first,length:(next < starts.count ? starts[next]:length)-first)
    }
}

extension PatchRow {
    static func caption(_ patch:String)->String {
        if patch.hasPrefix("未追跡ファイル\n") {return "新規 · 未追跡"}
        if patch.hasPrefix("初回コミット前\n") {return "新規 · 初回コミット前"}
        if patch.hasPrefix("Git の除外対象") {return "Git の除外対象"}
        if patch.hasPrefix("Git リポジトリでは") {return "Git 管理外"}
        return "HEAD → 作業ツリー"
    }
}

extension Rex {
    // Both transports pass the absolute file path as an argument, never shell source.
    static let diffScript = #"""
    takt_git() {
      "$git_program" --literal-pathspecs -c core.fsmonitor=false -c core.quotePath=false "$@"
    }
    takt_diff() {
      if test ! -e "$src" && test ! -L "$src"; then
        cd -P "$workspace"
        takt_git diff --no-ext-diff --no-textconv --no-color HEAD -- "./${src#"$workspace"/}"
        return 0
      fi
      cd -P "${src%/*}/"
      name="./${src##*/}"
      test -f "$name" && test ! -L "$name" || return 1
      if ! takt_git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        printf '%s\n' 'Git リポジトリではありません。'
        return 0
      fi
      untracked=$(takt_git ls-files --others --exclude-standard -- "$name")
      if test -n "$untracked"; then
        printf '%s\n' '未追跡ファイル'
      elif test -z "$(takt_git ls-files --cached -- "$name")"; then
        printf '%s\n' 'Git の除外対象のため差分を表示しません。'
        return 0
      elif takt_git rev-parse --verify --quiet HEAD >/dev/null; then
        takt_git diff --no-ext-diff --no-textconv --no-color HEAD -- "$name"
        return 0
      else
        printf '%s\n' '初回コミット前'
      fi
      takt_git diff --no-ext-diff --no-textconv --no-color --no-index -- /dev/null "$name" || test "$?" -eq 1
    }
    """#
}

struct GitChange:Identifiable,Equatable,Sendable {
    let path,status:String
    var id:String {path}
    var removed:Bool {status.contains("D")}
    var stageLabel:String? {
        guard status.count == 2,status.first != " ",status != "??",label != "競合" else {return nil}
        return status.last == " " ? "ステージ済み":"一部ステージ済み"
    }
    var label:String {
        if status=="??" {return "未追跡"}
        if status.contains("U") || ["AA","DD"].contains(status) {return "競合"}
        if removed {return "削除"}
        return status.contains("A") ? "追加":"変更"
    }
    static func parse(_ data:Data) throws -> [Self] {
        let fields = data.split(separator:0,omittingEmptySubsequences:false)
        guard data.last == 0,let first = fields.first,let prefix = String(data:first,encoding:.utf8) else {
            throw Failure("Git の状態を確認できません。")
        }
        var result = [Self]()
        for field in fields.dropFirst() where field.count > 3 {
            guard field[field.startIndex+2]==32,let status = String(data:field.prefix(2),encoding:.ascii),
                  let name = String(data:field.dropFirst(3),encoding:.utf8),name.utf8.starts(with:prefix.utf8) else {continue}
            let path = String(decoding:name.utf8.dropFirst(prefix.utf8.count),as:UTF8.self)
            guard WorkspacePath.allows(path) else {continue}
            result.append(Self(path:path,status:status))
        }
        return result
    }
}

extension Rex {
    func changes(root:URL,folder:RemoteFolder?,session:String) throws -> [GitChange] {
        let prefix = try folder.map{try remotePrefix($0)} ?? []
        guard folder == nil || folder?.path == root.path else {throw Failure("作業範囲が変わりました。")}
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:tmp,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer {try? FileManager.default.removeItem(at:tmp)}
        let target = tmp.appendingPathComponent("status")
        let spool = folder == nil ? tmp.appendingPathComponent("git").path : "/tmp/takt-"+UUID().uuidString
        let run = prefix+["run","-s",session,"--shell=none","--focus=false","--wait","--json","--","/bin/sh","-c"]
        let script = #"""
        set -eu
        umask 077
        cd -P "$1"
        if test "$3" = git; then test "$PWD" = "$1"; else test "$PWD" -ef "$1"; fi
        mkdir "$2"
        trap 'rm -f "$2/status"; rmdir "$2"' EXIT
        prefix=$("$3" rev-parse --show-prefix)
        printf '%s\0' "$prefix" > "$2/status"
        "$3" --no-optional-locks -c core.fsmonitor=false status --porcelain=v1 -z --no-renames --untracked-files=all -- . >> "$2/status"
        test "$(wc -c < "$2/status")" -le 3000000
        trap - EXIT
        """#
        let path = folder?.path ?? root.resolvingSymlinksInPath().path
        try Task.checkCancellation()
        _ = try call(run+[script,"takt",path,spool,folder == nil ? "/usr/bin/git":"git"])
        if let folder {
            guard try remotePrefix(folder)==prefix else {throw Failure("接続先が変わりました。")}
            defer {
                if (try? remotePrefix(folder)) == prefix {
                    _ = try? call(run+[#"/bin/rm -f "$1/status" && rmdir "$1""#,"takt",spool])
                }
            }
            _ = try call(prefix+["cp",":"+spool+"/status",target.path])
        }
        let data = try Data(contentsOf:folder == nil ? URL(fileURLWithPath:spool+"/status"):target)
        guard data.count <= 3_000_000 else {throw Failure("変更一覧が大きすぎます。")}
        return try GitChange.parse(data)
    }
}

struct NumberedSelection {
    enum Source:String {case code = "",head = "変更前",worktree = "変更後",display = "表示"}
    let source:Source
    let first:Int
    let last:Int

    // Speech pauses are allowed at word boundaries, never between digits.
    static func editText(_ input:String)->String {
        var text = OperationRequest.clean(input).replacingOccurrences(of:",",with:"、")
        for token in ["変更後の","変更前の","行目","から","まで","だけ","ここ","この部分","この選択範囲"] {
            text = text.replacingOccurrences(of:token+"、",with:token)
        }
        return text
    }

    private static func command(_ input:String)->String? {
        guard !input.contains(where:{$0.isNewline}),
              input.firstMatch(of:/[0-9０-９一二三四五六七八九十百千万億]\s+[0-9０-９一二三四五六七八九十百千万億]/) == nil else {return nil}
        return editText(input)
    }

    static func edit(_ input:String)->Self? {
        guard let text = command(input) else {return nil}
        for suffix in ["だけ修正","だけ修正して","だけ修正してください","だけ直して","だけ直してください"] where text.hasSuffix(suffix) {
            return Self(String(text.dropLast(suffix.count))+"選択")
        }
        return nil
    }

    func matchesEdit(_ sourceQuote:QuoteSource)->Bool {
        guard (source == .code && !sourceQuote.diff) || (source == .worktree && sourceQuote.diff),
              let lines = sourceQuote.selectedLines,lines.count == last-first+1 else {return false}
        return lines.allSatisfy{(first...last).contains($0)}
    }

    static func diagram(_ input:String)->Self? {
        guard let text = command(input) else {return nil}
        for suffix in ["図で説明して","図で説明してください","図解して","図解してください","図にして","図にしてください"] where text.hasSuffix(suffix) {
            return Self(String(text.dropLast(suffix.count))+"選択")
        }
        return nil
    }

    static func explanation(_ input:String)->Self? {
        if let lines = diagram(input) {return lines}
        guard let text = command(input) else {return nil}
        for suffix in ["説明して","説明してください","解説して","解説してください"] where text.hasSuffix(suffix) {
            return Self(String(text.dropLast(suffix.count))+"選択")
        }
        return nil
    }

    init?(_ input:String) {
        func line(_ value:Substring)->Int? {
            guard let n = Int(value) ?? OperationRequest.japaneseNumber(String(value)),
                  (1...999_999_999).contains(n) else {return nil}
            return n
        }
        guard let text = Self.command(input),
              let match = text.wholeMatch(of: /(?:(変更前|変更後|表示)の?)?([1-9][0-9]{0,8}|[一二三四五六七八九十百千万億]{1,24})行目?(?:から([1-9][0-9]{0,8}|[一二三四五六七八九十百千万億]{1,24})行目?(?:まで)?)?を?選択(?:して)?/),
              let source = Source(rawValue:String(match.1 ?? "")),let first = line(match.2),
              let last = line(match.3 ?? match.2),last >= first else {return nil}
        self.source = source
        self.first = first
        self.last = last
    }

    func range(in text:String,diff:Bool)throws -> Range<String.Index> {
        if diff && (source == .head || source == .worktree) {
            let rows = PatchRow.parse(text)
            let selected = try split(in:rows)
            let slice = rows[selected.range]
            let side = selected.right ? slice.compactMap(\.right) : slice.compactMap(\.left)
            guard let start = side.first?.patchLine,let end = side.last?.patchLine,start <= end,
                  let span = LineIndex(text).selection(start,end),let range = Range(span,in:text) else {
                throw Failure("指定した行を Diff 内で特定できません。")
            }
            // A contiguous display selection can also include the opposite side of a replacement.
            // Reject it if pairing would pull in rows outside the requested span.
            for (index,row) in rows.enumerated() where !selected.range.contains(index) {
                if row.left.map({(start...end).contains($0.patchLine)}) == true ||
                   row.right.map({(start...end).contains($0.patchLine)}) == true {
                    throw Failure("通常の Diff では別の行も含まれます。左右比較で範囲を指定してください。")
                }
            }
            return range
        }
        guard source == .display || (!diff && source == .code) else {
            throw Failure("Diff では「変更後の3行目」「変更前の3行目」「表示の3行目」のように指定してください。コードでは変更前後を付けずに指定してください。")
        }
        guard let span = LineIndex(text).selection(first-1,last-1),let range = Range(span,in:text) else {
            throw Failure("指定された行が表示中のファイルにありません。")
        }
        return range
    }

    func split(in rows:[PatchRow])throws -> PatchSelection {
        guard source == .head || source == .worktree else {
            throw Failure("左右比較では「変更後の3行目を選択して」のように変更前か変更後を指定してください。")
        }
        let right = source == .worktree
        func number(_ row:PatchRow)->Int? {right ? row.right?.number : row.left?.number}
        guard let start = rows.firstIndex(where:{number($0) == first}),
              let end = rows[start...].firstIndex(where:{number($0) == last}),
              !rows[start...end].contains(where:{$0.header != nil}),
              rows[start...end].compactMap(number).count == last-first+1 else {
            throw Failure("指定された範囲に差分に表示されていない行があります。")
        }
        return PatchSelection(right:right,anchor:start,end:end)
    }
}
