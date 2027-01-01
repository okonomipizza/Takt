import CoreGraphics
import Foundation

enum PreviewTint:String,Codable,CaseIterable,Sendable {
    case app,blue = "#496BEC",violet = "#9165DD",mint = "#1BAD92",amber = "#E39432",rose = "#E45E85"
    var label:String {
        switch self {
        case .app:"アプリに合わせる"
        case .blue:"青"
        case .violet:"紫"
        case .mint:"ミント"
        case .amber:"アンバー"
        case .rose:"ローズ"
        }
    }
}

struct Artifact:Codable {
    var pattern:String? = nil
    var previewTint:PreviewTint? = nil
    var previewRadius:Int? = nil
    struct Node:Codable,Identifiable {
        let id,label:String
        let file,style:String?
        let line:Int?
        var endLine:Int? = nil
        var group:String? = nil
        var symbol:String? = nil
        var tone:String? = nil
        var excerpt:String? = nil
        var sourceLink:Destination? {
            guard let file else {return nil}
            guard let line else {return Destination(path:file)}
            guard line > 0,(endLine ?? line) >= line else {return nil}
            return Destination(path:file,lines:line...(endLine ?? line),excerpt:excerpt)
        }
    }
    struct Edge:Codable {
        let from,to:String
        let label:String?
    }
    struct Content:Codable {let nodes:[Node];let edges:[Edge]}
    struct Action:Codable {let kind,label,target:String}
    let schemaVersion:Int
    let type,id,title,format:String
    let content:Content
    let actions:[Action]?
    var page:Int {format == "diagram" ? 2 : 3}

    struct Destination:Equatable {
        let path:String
        var lines:ClosedRange<Int>? = nil
        var diff = false
        var excerpt:String? = nil
        var title:String {
            if let lines {return "コード · "+path+" · "+String(lines.lowerBound)+"–"+String(lines.upperBound)+" 行"}
            return (diff ? "Diff · " : "ファイル · ")+path
        }
        func selection(in text:String) throws -> Range<String.Index>? {
            guard let lines else {return nil}
            let parts = text.split(omittingEmptySubsequences:false,whereSeparator:{$0.isNewline})
            if let excerpt {
                let needle = excerpt.split(omittingEmptySubsequences:false,whereSeparator:{$0.isNewline})
                var first:Int?
                for i in parts.indices where parts.count-i >= needle.count {
                    guard needle.indices.allSatisfy({parts[i+$0].utf8.elementsEqual(needle[$0].utf8)}) else {continue}
                    guard first == nil else {throw Failure("同じコードが複数あります。ファイルを開いて場所を確認してください。")}
                    first = i
                }
                guard let first else {throw Failure("図の作成時からコードが変わっています。ファイルを開いて確認してください。")}
                return parts[first].startIndex..<parts[first+needle.count-1].endIndex
            }
            guard lines.lowerBound > 0,lines.upperBound <= parts.count else {
                throw Failure("指定行がありません。ファイルの版を確認してください。")
            }
            return parts[lines.lowerBound-1].startIndex..<parts[lines.upperBound-1].endIndex
        }
    }

    func destination(_ action:Action)->Destination? {
        guard page == 2,let node = content.nodes.first(where:{$0.id == action.target}),
              let path = node.file,WorkspacePath.allows(path) else {return nil}
        switch action.kind {
        case "openFile":return Destination(path:path)
        case "presentDiff":return Destination(path:path,diff:true)
        case "highlight":
            return node.line == nil ? nil : node.sourceLink
        default:return nil
        }
    }

    static func decode(_ json:String) -> Artifact? {
        func valid(_ s:String,_ limit:Int)->Bool {
            !s.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && s.count <= limit && !s.contains("\0")
        }
        guard json.utf8.count <= 65536,let a = try? JSONDecoder().decode(Self.self,from:Data(json.utf8)),
              a.schemaVersion == 1,a.type == "artifact",valid(a.title,120),valid(a.id,64),
              ["diagram","preview"].contains(a.format),(1...40).contains(a.content.nodes.count),
              a.page == 3 || (a.previewTint == nil && a.previewRadius == nil),
              (0...30).contains(a.previewRadius ?? 14),
              a.content.edges.count <= 80,a.page == 2 || a.content.edges.isEmpty,
              (a.actions ?? []).count <= 8 else {return nil}
        let ids = Set(a.content.nodes.map(\.id))
        guard ids.count == a.content.nodes.count else {return nil}
        for node in a.content.nodes {
            guard valid(node.id,64),valid(node.label,500),
                  ["heading","body","field","button"].contains(node.style ?? "body") else {return nil}
            if let group=node.group,!valid(group,64) {return nil}
            if let symbol=node.symbol,!valid(symbol,128) {return nil}
            if let tone=node.tone,!["success","error","neutral"].contains(tone) {return nil}
            if let path = node.file {
                guard a.page == 2,WorkspacePath.allows(path),valid(path,512),!path.contains("\\"),!path.contains(":"),
                      path.components(separatedBy:"/").allSatisfy({!$0.isEmpty && $0 != "." && $0 != ".."}),
                      (node.line ?? 1)>0 else {return nil}
                if let end = node.endLine {
                    guard let start = node.line,end >= start else {return nil}
                }
                if let excerpt = node.excerpt {
                    guard let start = node.line,valid(excerpt,2048),excerpt.utf8.count <= 2048 else {return nil}
                    let count = excerpt.split(omittingEmptySubsequences:false,whereSeparator:{$0.isNewline}).count
                    guard count <= 32,count-1 == (node.endLine ?? start)-start else {return nil}
                }
            } else if node.line != nil || node.endLine != nil || node.excerpt != nil {return nil}
        }
        var seen = Set<[String]>()
        for action in a.actions ?? [] {
            guard valid(action.label,80),seen.insert([action.kind,action.target]).inserted else {return nil}
            if action.kind == "openPreview" {
                guard action.target == a.id else {return nil}
            } else if a.destination(action) == nil {return nil}
        }
        for edge in a.content.edges {
            guard ids.contains(edge.from),ids.contains(edge.to),valid(edge.label ?? "→",120) else {return nil}
        }
        return a
    }
}

struct VisualReply {
    var text:String
    var items:[Artifact] = []
    init(_ raw:String) {
        text = raw
        guard raw.utf8.count <= 512000,raw.contains("```takt-artifact") else {return}
        let lines = raw.replacingOccurrences(of:"\r\n",with:"\n").components(separatedBy:"\n")
        var remaining:[String] = [], i = 0
        while i < lines.count {
            guard lines[i] == "```takt-artifact" else {remaining.append(lines[i]);i+=1;continue}
            guard let end = lines[(i+1)...].firstIndex(of:"```"),
                  let a = Artifact.decode(lines[(i+1)..<end].joined(separator:"\n")),
                  items.count < 8,!items.contains(where:{$0.id == a.id}) else {items=[];return}
            items.append(a)
            i = end+1
        }
        text = remaining.joined(separator:"\n").trimmingCharacters(in:.whitespacesAndNewlines)
    }
}

struct PreviewReference:Codable,Equatable {
    let message,artifact:String
    let radius:Double
    let tint:PreviewTint

    struct Attachment {
        let agent:Harness
        let title,json:String
    }

    func resolve(in messages:[Message]) -> Attachment? {
        guard (0...30).contains(radius),let note = messages.first(where:{$0.id == message}),
              let agent = Harness(rawValue:note.role),
              let item = VisualReply(note.body).items.first(where:{$0.page == 3 && $0.id == artifact}) else {return nil}
        let appearance = VisualVersion.Draft(comment:"",radius:radius,tint:tint)
        guard let json = try? appearance.applying(to:item).visualJSON() else {return nil}
        return Attachment(agent:agent,title:item.title,json:json)
    }
}

struct PreviewPointer:Equatable {
    let version:VisualHistory.Entry.Key
    let quote:ContextTray.Item

    func resolve(_ entry:(String,Artifact)?) -> ContextTray.Item? {
        guard let entry,entry.1.page == 3,version.message == entry.0,version.artifact == entry.1.id else {return nil}
        return quote
    }
}

struct PreviewRegion:Equatable {
    let rect:CGRect
    let size:CGSize
    init?(_ start:CGPoint,_ end:CGPoint,size:CGSize) {
        guard [start.x,start.y,end.x,end.y,size.width,size.height].allSatisfy(\.isFinite),
              size.width > 0,size.height > 0 else {return nil}
        let drag = CGRect(x:min(start.x,end.x),y:min(start.y,end.y),
                          width:abs(end.x-start.x),height:abs(end.y-start.y))
        let clipped = drag.intersection(CGRect(origin:.zero,size:size))
        guard !clipped.isNull,clipped.width >= 3,clipped.height >= 3 else {return nil}
        rect = clipped
        self.size = size
    }
    func nodes(_ item:Artifact,frames:[String:CGRect])->[Artifact.Node] {
        item.content.nodes.filter {node in
            guard let frame = frames[node.id] else {return false}
            return !rect.intersection(frame).isEmpty
        }
    }
    func quote(_ item:Artifact,message:String,frames:[String:CGRect],radius:Double,tint:PreviewTint = .app)->ContextTray.Item? {
        guard item.page == 3,!message.isEmpty,radius.isFinite,
              item.content.nodes.allSatisfy({frames[$0.id]?.isEmpty == false}) else {return nil}
        let hits = nodes(item,frames:frames)
        let header = "Preview「\(item.title)」 [発言 \(message) · \(item.id) · 範囲]"
        let geometry = String(format:"左上原点 pt · x %.1f y %.1f 幅 %.1f 高さ %.1f / 全体 %.1f × %.1f · 角丸 %.1f",
                              rect.minX,rect.minY,rect.width,rect.height,size.width,size.height,radius)
        let labels = hits.map{"[\($0.id) · \($0.style ?? "body")] \($0.label)"}.joined(separator:"\n")
        let details = labels.isEmpty ? "余白（要素なし）":String(labels.prefix(4000))+(labels.count > 4000 ? "\n…（抜粋）":"")
        return .init(text:[header,geometry+" · 配色 "+tint.rawValue,details].joined(separator:"\n"),pinned:false,
                     preview:PreviewReference(message:message,artifact:item.id,radius:radius,tint:tint))
    }
}

// IDs from the harness are only unique within a reply.
struct VisualHistory {
    struct Entry:Identifiable {
        struct Key:Hashable {let message,artifact:String}
        let id:Key
        let agent:String
        let item:Artifact
    }
    let entries:[Entry]
    init(messages:[Message],page:Int) {
        var result = [Entry]()
        for note in messages where Harness(rawValue:note.role) != nil && note.body.contains("```takt-artifact") {
            for item in VisualReply(note.body).items where item.page == page {
                result.append(Entry(id:.init(message:note.id,artifact:item.id),agent:note.role,item:item))
            }
        }
        entries = result
    }
    func index(_ key:Entry.Key)->Int? {entries.firstIndex{$0.id == key}}
    func neighbor(_ key:Entry.Key,offset:Int)->Entry? {
        guard let i = index(key),[-1,1].contains(offset),entries.indices.contains(i+offset) else {return nil}
        return entries[i+offset]
    }
}

extension Rex {
    struct ReaderContent:Sendable {
        let file:URL
        let diff:Bool
        let body:String
        let selected:Range<String.Index>?
    }

    func readerContent(_ file:URL,diff:Bool,root:URL,folder:RemoteFolder?,snapshot:Snapshot,
                       link:Artifact.Destination? = nil) throws -> ReaderContent {
        let value:String
        if let folder {
            guard folder.server == snapshot.host,folder.path == root.path else {throw Failure("サーバーが変わりました。")}
            value = try remoteRead(file,folder:folder,session:snapshot.session,diff:diff)
        } else {
            value = diff ? try self.diff(file,root:root,session:snapshot.session) : try text(file,root:root)
        }
        return ReaderContent(file:file,diff:diff,body:value,selected:try link?.selection(in:value))
    }

    func diagramContent(_ link:Artifact.Destination,root:URL,folder:RemoteFolder?,snapshot:Snapshot,
                        scope:ReferenceScope) throws -> ReaderContent {
        guard scope.host == snapshot.host,scope.root == root.path,WorkspacePath.allows(link.path),
              !scope.branch.isEmpty,!scope.session.isEmpty else {throw Failure("図の参照先が変わりました。")}
        let candidate = root.appendingPathComponent(link.path)
        let target:URL
        if let folder {
            try folder.check(candidate.path)
            target = candidate
        } else {
            guard try connect().sameTerminal(as:snapshot) else {throw Failure("Takt Server の接続が変わりました。再接続してください。")}
            target = try Self.checked(candidate,in:root)
        }
        return try readerContent(target,diff:link.diff,root:root,folder:folder,snapshot:snapshot,link:link)
    }
}
