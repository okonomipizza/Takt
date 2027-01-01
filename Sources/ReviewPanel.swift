import SwiftUI

@MainActor final class ReviewQueue:ObservableObject {
    @Published var current:EditReview?
    private var accepted:UUID?
    func decide(_ id:UUID,_ allow:Bool) {
        guard current?.id == id else {return}
        accepted = allow ? id:nil
        current = nil
    }
    func review(_ change:EditReview) async throws -> Bool {
        guard current == nil else {return false}
        accepted = nil
        current = change
        defer {current = nil; accepted = nil}
        let end = ContinuousClock.now.advanced(by:.seconds(180))
        while current != nil && ContinuousClock.now < end {
            try await Task.sleep(for:.milliseconds(100))
        }
        try Task.checkCancellation()
        return accepted == change.id
    }
}

struct ReviewProgress {
    private let request:UUID
    private let count:Int
    private(set) var index = 0
    private(set) var checked:Set<Int> = []

    init(_ change:EditReview) {
        request = change.id
        count = change.files.count
    }
    mutating func move(_ delta:Int) {
        index = min(count-1,max(0,index+delta))
    }
    mutating func toggle() {
        if !checked.insert(index).inserted {checked.remove(index)}
    }
    func ready(_ change:EditReview) -> Bool {
        request == change.id && count > 0 && checked.count == count
    }
}

struct ReviewPanel:View {
    let change:EditReview
    let codeSize:Double
    let decide:(Bool)->Void
    @LocalState private var progress:ReviewProgress

    @LocalState private var split:Bool
    let accent:Color
    init(change:EditReview,codeSize:Double,accent:Color = .accentColor,split:Bool = false,decide:@escaping (Bool)->Void) {
        _split = LocalState(initialValue:split)
        self.accent = accent
        self.change = change
        self.codeSize = codeSize
        self.decide = decide
        _progress = LocalState(initialValue:ReviewProgress(change))
    }
    var body:some View {
        let file = change.files[progress.index]
        let rows = ReviewPatch.rows(file.diff)
        let checked = progress.checked.contains(progress.index)
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Label(change.presenter.rawValue+" のファイル変更",systemImage:"checkmark.shield").font(.title2.bold())
                Spacer()
                Text("確認済み \(progress.checked.count) / \(change.files.count)").monospacedDigit().foregroundStyle(.secondary)
            }
            if let folder = change.remote {
                Label("Remote · "+folder.label+" · "+folder.server,systemImage:"network").foregroundStyle(.orange)
            }
            Text(verbatim:change.root.path).font(.caption.monospaced()).textSelection(.enabled)
            HStack {
                Text(file.operation == "delete" ? "削除":file.operation == "add" ? "追加":"更新")
                    .foregroundStyle(file.operation == "delete" ? Color.red:.accentColor)
                Text(verbatim:file.id).bold().textSelection(.enabled)
                Spacer()
                if change.files.count > 1 {
                    Button {progress.move(-1)} label:{Image(systemName:"chevron.left")}
                        .keyboardShortcut(.leftArrow,modifiers:[.control,.shift,.command]).disabled(progress.index == 0)
                        .help("前のファイル（⌃⇧⌘←）")
                    Text("\(progress.index+1) / \(change.files.count)").monospacedDigit()
                    Button {progress.move(1)} label:{Image(systemName:"chevron.right")}
                        .keyboardShortcut(.rightArrow,modifiers:[.control,.shift,.command]).disabled(progress.index+1 == change.files.count)
                        .help("次のファイル（⌃⇧⌘→）")
                }
            }
            HStack {
                Text(rows.isEmpty ? "提案の原文" : split ? "左右比較" : "統合差分").foregroundStyle(.secondary)
                Spacer()
                if !rows.isEmpty {
                    Button(split ? "統合差分に戻る" : "左右比較",systemImage:"rectangle.split.2x1"){
                        split.toggle()
                    }.keyboardShortcut("f",modifiers:[.control,.shift,.command]).help("比較表示を切り替え（⌃⇧⌘F）")
                }
            }
            Group {
                if split && !rows.isEmpty {
                    Comparison(rows:rows,size:codeSize,accent:accent,path:file.id,cite:{_ in},selection:.constant(nil),reviewing:true)
                } else {
                    ScrollView {
                        Text(ReviewPatch.colored(file.diff,accent:accent))
                            .font(.system(size:codeSize,design:.monospaced)).textSelection(.enabled)
                            .fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading).padding()
                    }
                }
            }.id(progress.index).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
                .background(.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:14))
            Button {progress.toggle()} label:{
                Label("このファイルと差分を確認しました　⌃⇧⌘E",systemImage:checked ? "checkmark.square.fill":"square")
                    .foregroundStyle(checked ? Color.accentColor:Color.primary)
            }.buttonStyle(.plain).keyboardShortcut("e",modifiers:[.control,.shift,.command])
                .accessibilityValue(checked ? "確認済み":"未確認")
            HStack {
                Button("拒否"){decide(false)}.keyboardShortcut(.cancelAction)
                Spacer()
                Text("全ファイルを確認後に許可　⌃⇧⌘Return").font(.caption).foregroundStyle(.secondary)
                Button("今回だけ許可"){
                    if progress.ready(change) {decide(true)}
                }.disabled(!progress.ready(change)).buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return,modifiers:[.control,.shift,.command])
            }
        }.padding(22).frame(minWidth:520,idealWidth:680,minHeight:440,idealHeight:500)
    }
}

enum ReviewPatch {
    // The normal reader can skip metadata. Approval must show every supplied line.
    static func rows(_ diff:String) -> [PatchRow] {
        guard diff.hasPrefix("@@ "),diff.utf8.count <= 128000 else {return []}
        var old = 0, new = 0
        let lines = diff.components(separatedBy:"\n")
        func count(_ token:Substring,_ sign:Character) -> Int? {
            guard token.first == sign else {return nil}
            let pair = token.dropFirst().split(separator:",",omittingEmptySubsequences:false)
            guard (1...2).contains(pair.count),pair.allSatisfy({!$0.isEmpty && $0.utf8.allSatisfy{ (48...57).contains($0) }}) else {return nil}
            return pair.count == 1 ? 1 : Int(pair[1])
        }
        for (i,line) in lines.enumerated() {
            if line.hasPrefix("@@ ") {
                let parts = line.split(separator:" ")
                guard old == 0,new == 0,parts.count >= 4,parts[3] == "@@",
                      let a = count(parts[1],"-"),let b = count(parts[2],"+") else {return []}
                old = a
                new = b
            } else if line.hasPrefix("-") {old -= 1}
            else if line.hasPrefix("+") {new -= 1}
            else if line.hasPrefix(" ") {old -= 1;new -= 1}
            else if i != lines.count-1 || !line.isEmpty {return []}
            if old < 0 || new < 0 {return []}
        }
        guard old == 0,new == 0 else {return []}
        return PatchRow.parse(diff)
    }

    static func colored(_ diff:String,accent:Color) -> AttributedString {
        guard diff.utf8.count <= 128000 else {return AttributedString(diff)}
        var result = AttributedString()
        for (i,line) in diff.components(separatedBy:"\n").enumerated() {
            if i > 0 {result.append(AttributedString("\n"))}
            var part = AttributedString(line)
            if line.hasPrefix("+") {part.backgroundColor = Color.mint.opacity(0.17)}
            if line.hasPrefix("-") {part.backgroundColor = Color.red.opacity(0.17)}
            if line.hasPrefix("@@ ") {part.foregroundColor = accent}
            result.append(part)
        }
        return result
    }
}
