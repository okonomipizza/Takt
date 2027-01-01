import SwiftUI

enum ReplyBlock: Equatable {
    case literal(String), paragraph(String), heading(Int,String), bullet(String,String), code(String,String)

    static func parse(_ raw:String) -> [Self] {
        guard raw.utf8.count <= 512000, !raw.contains("```takt-artifact") else {return [.literal(raw)]}
        let lines = raw.replacingOccurrences(of:"\r\n",with:"\n").components(separatedBy:"\n")
        var blocks:[Self] = [], pending:[String] = [], index = 0
        func flush() {
            if !pending.isEmpty {
                blocks.append(.paragraph(pending.joined(separator:"\n")))
                pending.removeAll()
            }
        }
        while index < lines.count {
            guard blocks.count < 512 else {return [.literal(raw)]}
            let line = lines[index]
            index += 1
            if line.hasPrefix("```") {
                let fence = line.prefix(while:{$0 == "`"})
                let language = line.dropFirst(fence.count).trimmingCharacters(in:.whitespaces)
                guard !language.contains("`"), let end = lines[index...].firstIndex(of:String(fence)) else {return [.literal(raw)]}
                flush()
                blocks.append(.code(language,lines[index..<end].joined(separator:"\n")))
                index = end+1
            } else if line.trimmingCharacters(in:.whitespaces).isEmpty {
                flush()
            } else if let space = line.firstIndex(of:" ") {
                let prefix = String(line[..<space])
                let body = String(line[line.index(after:space)...])
                if (1...6).contains(prefix.count),prefix.allSatisfy({$0 == "#"}) {
                    flush()
                    blocks.append(.heading(prefix.count,body))
                } else if ["-","*","+"].contains(prefix) {
                    flush()
                    blocks.append(.bullet("•",body))
                } else if prefix.hasSuffix("."), (2...10).contains(prefix.count),prefix.dropLast().allSatisfy(\.isNumber) {
                    flush()
                    blocks.append(.bullet(prefix,body))
                } else {pending.append(line)}
            } else {pending.append(line)}
        }
        flush()
        return blocks
    }

    static func inline(_ value:String) -> AttributedString {
        guard !value.contains("["), !value.contains("<"), !value.contains("\\"),
              value.contains("**") || value.contains("`"),
              var result = try? AttributedString(markdown:value,options:.init(interpretedSyntax:.inlineOnlyPreservingWhitespace))
        else {return AttributedString(value)}
        result.link = nil
        return result
    }
}

struct ReplyMarkdown:View {
    let blocks:[ReplyBlock]
    let size:Double
    let codeSize:Double
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            ForEach(blocks.indices,id:\.self) { index in
                switch blocks[index] {
                case .literal(let text): Text(verbatim:text)
                case .paragraph(let text): Text(ReplyBlock.inline(text))
                case let .heading(level,text):
                    Text(ReplyBlock.inline(text)).font(.system(size:size+Double(max(1,6-level*2)),weight:.semibold))
                case let .bullet(marker,text):
                    HStack(alignment:.firstTextBaseline,spacing:8) {
                        Text(verbatim:marker).foregroundStyle(.secondary)
                        Text(ReplyBlock.inline(text))
                    }.padding(.leading,4)
                case let .code(language,source):
                    VStack(alignment:.leading,spacing:8) {
                        if !language.isEmpty {
                            Text(verbatim:language).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        ScrollView(.horizontal) {
                            Text(verbatim:source).font(.system(size:codeSize,design:.monospaced)).fixedSize()
                        }.fixedSize(horizontal:false,vertical:true)
                    }.padding(12).background(Color.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:12))
                }
            }
        }.font(.system(size:size)).lineSpacing(3).textSelection(.enabled)
    }
}
