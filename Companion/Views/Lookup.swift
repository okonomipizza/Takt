import SwiftUI

enum Lookup:String,CaseIterable {
  case find = "本文を検索", line = "行へ移動", symbol = "宣言へ移動", file = "ファイルを開く", project = "ワークスペース内を検索"
  var remote:Bool { self == .file || self == .project }
  var key:KeyEquivalent {
    switch self {case .line:"g"; case .symbol:"o"; case .file:"p"; default:"f"}
  }
  var modifiers:EventModifiers {
    switch self {case .line:.control; case .symbol,.project:[.shift,.command]; default:.command}
  }
}

struct Hit:Decodable,Sendable {
  let path:String
  let line:Int
  var excerpt:String?
  var version:String?
  var range:NSRange?
}

extension Model {
  func closeLookup() {
    cancelRequest("search")
    lookup = nil; previewRange = nil; hits = []; searchNote = ""
  }
  func beginLookup(_ mode:Lookup) {
    closeLookup()
    interacted()
    lookup = mode
  }
  func jump(_ line:Int, span:NSRange? = nil) {
    guard line > 0, let ns = span ?? LineIndex(reading.text).selection(line-1,line-1),
          let r = Range(ns,in:reading.text) else {return}
    cancelRequest()
    interacted()
    trail.push(visit)
    reading.share = false
    manualSelection = false
    reading.offset = .zero
    reading.selection = TextSelection(range:r)
    save()
  }
}

struct LookupPanel:View {
  @ObservedObject var m:Model
  let mode:Lookup
  @LocalState var query = ""
  @LocalState var index = 0
  @FocusState var focused:Bool
  var composing:Bool { (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true }
  func move(_ n:Int) {
    guard !composing, !m.hits.isEmpty else {return}
    index = (index+n+m.hits.count)%m.hits.count
    m.previewRange = m.hits[index].range
  }
  func choose(_ n:Int) {
    guard !composing, m.hits.indices.contains(n) else {return}
    let hit = m.hits[n]
    m.closeLookup()
    if mode.remote {
      var args:Dict = ["path":hit.path,"line":hit.line]
      args["expected"] = hit.version
      m.request("show_code",args)
    } else { m.jump(hit.line,span:hit.range) }
  }
  var body:some View {
    VStack(alignment:.leading,spacing:4) {
      HStack {
        TextField(mode.rawValue,text:$query).focused($focused).onSubmit {choose(index)}
          .onMoveCommand { if $0 == .up {move(-1)} else if $0 == .down {move(1)} }
          .onExitCommand {m.closeLookup()}
        Text(m.searchNote).foregroundStyle(.secondary)
        if !m.hits.isEmpty {
          Text("\(index+1) / \(m.hits.count)").monospacedDigit()
          Button("前へ",systemImage:"chevron.up"){move(-1)}.keyboardShortcut("g",modifiers:[.shift,.command])
          Button("次へ",systemImage:"chevron.down"){move(1)}.keyboardShortcut("g")
        }
        Button("閉じる",systemImage:"xmark"){m.closeLookup()}
      }.labelStyle(.iconOnly)
      if mode.remote || mode == .symbol {
        ForEach(m.hits.indices.filter{abs($0-index) <= 2},id:\.self) { i in
          let item = m.hits[i]
          Button { choose(i) } label:{
            Text(verbatim:"\(item.path)  \(item.line)   " + (item.excerpt ?? ""))
              .lineLimit(1).truncationMode(.middle).frame(maxWidth:.infinity,alignment:.leading).padding(4)
              .background(Color.accentColor.opacity(i == index ? 0.15 : 0),in:RoundedRectangle(cornerRadius:5))
          }.buttonStyle(.plain)
        }
      }
    }.padding(6).onAppear {focused = true}
      .onChange(of:m.symbols) { _,_ in if mode == .symbol {local()} }
      .task(id:query) {
        m.cancelRequest("search")
        index = 0; m.hits = []; m.previewRange = nil; m.searchNote = ""
        if !mode.remote { local(); return }
        guard m.features.contains("search") else {m.searchNote = "接続先の takt-reader を更新してください";return}
        guard !query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return}
        m.searchNote = "検索中…"
        repeat {try? await Task.sleep(for:.milliseconds(200))} while composing && !Task.isCancelled
        guard !Task.isCancelled, m.lookup == mode else {return}
        m.request("search",["query":query,"body":mode == .project])
      }
  }
  func local() {
    let text = m.reading.text
    let lines = LineIndex(text)
    func hit(_ n:Int,_ label:String) -> Hit? {
      guard n > 0, let r = lines.selection(n-1,n-1) else {return nil}
      return Hit(path:"",line:n,excerpt:label,range:r)
    }
    index = 0
    if mode == .line {
      m.hits = [hit(Int(query) ?? 0,"")].compactMap{$0}
    } else if mode == .symbol {
      m.hits = m.symbols.filter{query.isEmpty || $0.label.localizedCaseInsensitiveContains(query)}.compactMap{hit($0.start,$0.label)}
    } else if !query.isEmpty {
      var found = [Hit]()
      var start = text.startIndex
      while start < text.endIndex, let r = text.range(of:query,options:.caseInsensitive,range:start..<text.endIndex), !r.isEmpty {
        let ns = NSRange(r,in:text)
        found.append(Hit(path:"",line:lines.line(at:ns.location)+1,range:ns))
        start = r.upperBound
        if found.count == 10000 {m.searchNote = "先頭1万件";break}
      }
      m.hits = found
    }
    if m.hits.isEmpty && !query.isEmpty {m.searchNote = "該当なし"}
    m.previewRange = m.hits.first?.range
  }
}
