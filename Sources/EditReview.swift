import Foundation

struct EditReview: Identifiable, Sendable {
    struct File: Identifiable, Sendable {
        let id:String
        let operation:String
        let diff:String
        let original:Data?
        let url:URL
    }
    let id = UUID()
    var presenter:Harness = .codex
    typealias ReadRemote = (URL,String) throws -> Data?
    let remote:RemoteFolder?
    let root:URL
    let thread,turn,item:String
    let files:[File]

    private static func snapshot(_ url:URL,root:URL,add:Bool) throws -> Data? {
        let fm = FileManager.default
        let path = url.standardizedFileURL.path
        let base = root.standardizedFileURL.path
        guard base != "/", path.hasPrefix(base+"/"),
              try Rex.checked(url,in:root).path == path,
              fm.fileExists(atPath:url.deletingLastPathComponent().path) else {throw Failure("編集先を確認できません。")}
        let relative = String(path.dropFirst(base.count+1))
        guard WorkspacePath.allows(relative) else {throw Failure("保護対象のパスです。")}
        if add {
            guard !fm.fileExists(atPath:path),(try? fm.destinationOfSymbolicLink(atPath:path)) == nil else {
                throw Failure("新規ファイルのパスが使用されています。")
            }
            return nil
        }
        let info = try fm.attributesOfItem(atPath:path)
        guard info[.type] as? FileAttributeType == .typeRegular,
              info[.referenceCount] as? Int == 1, (info[.size] as? Int ?? Int.max) <= 1_048_576 else {
            throw Failure("ファイル形式またはサイズが対象外です。")
        }
        let data = try Data(contentsOf:url)
        guard !data.contains(0),String(data:data,encoding:.utf8) != nil else {throw Failure("バイナリファイルです。")}
        return data
    }
    init?(root:URL,thread:String,turn:String,item:String,changes:[[String:Any]],remote:RemoteFolder? = nil,
          read:ReadRemote = {_,_ in throw Failure("接続先を確認できません。")}) {
        let base = remote == nil ? root.standardizedFileURL.resolvingSymlinksInPath() : root
        if let remote {guard remote.path == root.path,RemoteFolder.valid(root.path) else {return nil}}
        self.remote = remote
        guard !thread.isEmpty,!turn.isEmpty,!item.isEmpty,(1...20).contains(changes.count) else {return nil}
        var result:[File] = []
        var bytes = 0
        for change in changes {
            guard let path = change["path"] as? String,!path.isEmpty,
                  !path.components(separatedBy:"/").contains(".."),
                  path.rangeOfCharacter(from:.controlCharacters) == nil,
                  let kind = change["kind"] as? [String:Any], let op = kind["type"] as? String,
                  ["update","add","delete"].contains(op),kind["move_path"] == nil || kind["move_path"] is NSNull,
                  kind["movePath"] == nil || kind["movePath"] is NSNull,
                  let diff = change["diff"] as? String,!diff.isEmpty else {return nil}
            bytes += diff.utf8.count
            guard bytes <= 512_000 else {return nil}
            let url = path.hasPrefix("/") ? URL(fileURLWithPath:path) : base.appendingPathComponent(path)
            guard !result.contains(where:{$0.url.path.lowercased() == url.path.lowercased()}) else {return nil}
            do {
                let original:Data?
                if let remote {
                    let absolute = path.hasPrefix("/") ? path : base.path+"/"+path
                    try remote.check(absolute)
                    guard url.path.utf8.elementsEqual(absolute.utf8),
                          absolute.utf8.starts(with:(base.path+"/").utf8),
                          WorkspacePath.allows(String(absolute.dropFirst(base.path.count+1))) else {return nil}
                    original = try read(url,op)
                    guard (original == nil) == (op == "add") else {return nil}
                } else {original = try Self.snapshot(url,root:base,add:op=="add")}
                result.append(File(id:String(url.path.dropFirst(base.path.count+1)),operation:op,diff:diff,original:original,url:url))
            } catch {return nil}
        }
        self.root = base
        self.thread = thread
        self.turn = turn
        self.item = item
        files = result
    }
    func unchanged(read:ReadRemote = {_,_ in throw Failure("接続先を確認できません。")}) -> Bool {
        do {
            return try files.allSatisfy {file in
                if remote != nil {return try read(file.url,file.operation) == file.original}
                return try Self.snapshot(file.url,root:root,add:file.operation=="add") == file.original
            }
        } catch {return false}
    }
}

struct EditScope {
    struct Target {
        let path:String
        let lines:Set<Int>?
        var label:String {
            guard let lines else {return path+" · 全文"}
            var ranges:[ClosedRange<Int>] = []
            for line in lines.sorted() {
                if let last = ranges.last,last.upperBound == line-1 {
                    ranges[ranges.count-1] = last.lowerBound...line
                } else {ranges.append(line...line)}
            }
            let parts = ranges.map{$0.lowerBound == $0.upperBound ? String($0.lowerBound) : "\($0.lowerBound)–\($0.upperBound)"}
            return path+" · "+parts.joined(separator:"、")+" 行目"
        }
    }
    let targets:[Target]
    init(_ sources:[QuoteSource]) {
        let restricted = sources.contains{$0.selectedLines != nil}
        let groups = Dictionary(grouping:sources){Data($0.path.utf8)}
        targets = groups.values.compactMap { group -> Target? in
            guard let first = group.first else {return nil}
            if !restricted {
                return group.contains(where:{!$0.diff}) ? Target(path:first.path,lines:nil) : nil
            }
            let code = group.filter{!$0.diff}.compactMap(\.selectedLines)
            let diff = group.filter{$0.diff}.compactMap(\.selectedLines)
            let a = Set(code.joined()), b = Set(diff.joined())
            let lines = (code.isEmpty ? b : diff.isEmpty ? a : a.intersection(b)).filter{$0 > 0}
            return lines.isEmpty ? nil : Target(path:first.path,lines:lines)
        }.sorted{$0.path.utf8.lexicographicallyPrecedes($1.path.utf8)}
    }
}

extension Harness {
    func usesQuotedEdit(_ sources:[QuoteSource]) -> Bool {
        self == .pi || sources.contains{$0.selectedLines != nil}
    }
}

// A read-only harness proposes exact replacements. Takt validates and applies them after review.
struct QuotedEdit {
    private struct Proposal:Decodable {
        let path:String
        let line:Int
        let before,after:[String]
    }
    let review:EditReview
    private let output:Data
    let diffSources:[QuoteSource]

    init(answer:String,root:URL,sources:[QuoteSource],run:String,agent:Harness = .pi,remote:RemoteFolder? = nil,read:EditReview.ReadRemote = {_,_ in throw Failure("未接続")}) throws {
        let invalid = Failure(agent.rawValue+" の提案が引用したコードと一致しません。変更はありません。")
        let parts = answer.replacingOccurrences(of:"\r\n",with:"\n").components(separatedBy:"```takt-edit\n")
        guard parts.count == 2,parts[0].isEmpty || parts[0].hasSuffix("\n"),
              parts[1].utf8.count <= 512000 else {throw invalid}
        let body = parts[1].trimmingCharacters(in:.whitespacesAndNewlines)
        guard body.hasSuffix("\n```") else {throw invalid}
        let data = Data(body.dropLast(4).utf8)
        let decoder = JSONDecoder()
        let proposals:[Proposal]
        if let single = try? decoder.decode(Proposal.self,from:data) {
            proposals = [single]
        } else if let batch = try? decoder.decode([Proposal].self,from:data) {
            proposals = batch.sorted {$0.line < $1.line}
        } else {throw invalid}
        guard proposals.count <= 64,let path = proposals.first?.path,
              let source = sources.first(where:{$0.allowsProposal && $0.path.utf8.elementsEqual(path.utf8)}) else {throw invalid}
        guard let target = EditScope(sources).targets.first(where:{$0.path.utf8.elementsEqual(path.utf8)}) else {throw invalid}
        diffSources = sources.filter {$0.path.utf8.elementsEqual(path.utf8) && $0.diff && $0.allowsProposal}
        let codeSources = sources.filter {!$0.diff && $0.path.utf8.elementsEqual(path.utf8)}
        _ = try source.file(in:root)
        var hunks:[String] = []
        var next = 1, offset = 0
        for p in proposals {
            guard p.path.utf8.elementsEqual(path.utf8),p.line >= next,p.line <= 1_048_577,
                  !p.before.isEmpty,!p.after.isEmpty,
                  (p.before+p.after).allSatisfy({!$0.contains(where:{$0.isNewline || ($0.isASCII && $0 != "\t" && $0.asciiValue! < 32)})}),
                  !p.before.joined(separator:"\n").utf8.elementsEqual(p.after.joined(separator:"\n").utf8)
            else {throw invalid}
            hunks.append("@@ -\(p.line),\(p.before.count) +\(p.line+offset),\(p.after.count) @@\n" +
                (p.before.map{"-"+$0}+p.after.map{"+"+$0}).joined(separator:"\n"))
            next = p.line+p.before.count
            offset += p.after.count-p.before.count
        }
        guard var change = EditReview(root:root,thread:run,turn:run,item:agent.rawValue.lowercased()+"-edit",changes:[
            ["path":path,"kind":["type":"update"],"diff":hunks.joined(separator:"\n")]
        ],remote:remote,read:read),let original = change.files.first?.original,let text = String(data:original,encoding:.utf8),
              codeSources.allSatisfy({$0.matches(text)}) else {throw invalid}
        let separator = text.contains("\r\n") ? "\r\n":"\n"
        let lines = text.components(separatedBy:separator)
        guard lines.allSatisfy({!$0.utf8.contains(13) && !$0.utf8.contains(10)}) else {throw invalid}
        var result:[String] = []
        var cursor = 0
        for p in proposals {
            let start = p.line-1
            guard start < lines.count,p.before.count <= lines.count-start else {throw invalid}
            let range = start..<(start+p.before.count)
            if let allowed = target.lines,!range.allSatisfy({allowed.contains($0+1)}) {throw invalid}
            guard zip(lines[range],p.before).allSatisfy({$0.utf8.elementsEqual($1.utf8)}) else {throw invalid}
            result.append(contentsOf:lines[cursor..<start])
            result.append(contentsOf:p.after)
            cursor = range.upperBound
        }
        result.append(contentsOf:lines[cursor...])
        output = Data(result.joined(separator:separator).utf8)
        guard output != original,output.count <= 1_048_576 else {throw invalid}
        change.presenter = agent
        review = change
    }

    func verifyDiff(_ read:(URL)throws -> String) -> Bool {
        if diffSources.isEmpty {return true}
        guard let current = try? read(review.files[0].url) else {return false}
        return diffSources.allSatisfy {$0.matches(current)}
    }

    func apply(ledger:RunLedger,accepted:Bool,
               read:EditReview.ReadRemote = {_,_ in throw Failure("未接続")},
               publish:(EditReview.File,Data)throws -> Void = {_,_ in throw Failure("未接続")},
               readDiff:(URL)throws -> String = {_ in throw Failure("Diff 未確認")}) throws -> Bool {
        try Task.checkCancellation()
        guard ledger.id == review.thread else {throw Failure("実行が一致しません。")}
        let allow = accepted && verifyDiff(readDiff) && review.unchanged(read:read)
        try ledger.decide(review,decision:allow ? .accept : accepted ? .recheckFailed : .decline)
        guard allow else {return false}
        try Task.checkCancellation()
        guard review.unchanged(read:read) else {throw Failure("承認後にファイルが変わりました。")}
        if review.remote != nil {try publish(review.files[0],output)}
        else {try output.write(to:review.files[0].url,options:.atomic)}
        return true
    }
}
