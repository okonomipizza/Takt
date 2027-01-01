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
