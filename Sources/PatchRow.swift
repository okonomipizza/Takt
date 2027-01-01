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
