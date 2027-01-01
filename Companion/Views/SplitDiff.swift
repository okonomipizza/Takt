import SwiftUI

struct PatchKey:Hashable {
  let root:UUID
  let path,version:String
  let head:String?
  let ignore:Bool
}

struct PatchLayout:Sendable {
  var rows = [PatchRow]()
  var hunks = [Int]()
  var spans = [Int:NSRange]()
  var maxWidth = 0
  init(_ text:String = "") {
    rows = PatchRow.parse(text)
    for (i,row) in rows.enumerated() {
      if row.header != nil {hunks.append(i)}
      for line in [row.left,row.right].compactMap({$0}) {
        maxWidth = max(maxWidth,line.text.utf8.count + line.text.utf8.filter{$0 == 9}.count*8 + (line.noNewline ? 24:0))
      }
      guard row.changed, let a = row.left,let b = row.right,
            max(a.text.utf8.count,b.text.utf8.count) <= 2048 else {continue}
      let prefix = zip(a.text,b.text).prefix(while:{$0 == $1}).count
      let suffix = zip(a.text.dropFirst(prefix).reversed(),b.text.dropFirst(prefix).reversed()).prefix(while:{$0 == $1}).count
      guard prefix + suffix >= 2 else {continue}
      for line in [a,b] {
        let body = line.text.dropFirst(prefix).dropLast(suffix)
        if !body.isEmpty {spans[line.patchLine] = NSRange(body.startIndex..<body.endIndex,in:line.text)}
      }
    }
  }
}

struct SplitDiff:View {
  @ObservedObject var m: Model
  @Environment(\.colorScheme) var scheme
  @LocalState var fold = false
  @LocalState var layout = PatchLayout()
  @LocalState var loaded:PatchKey?
  @LocalState var colors = [Int:ArraySlice<UInt8>]()
  @LocalState var anchor:Int?
  @LocalState var horizontal:CGFloat = 0
  var key:PatchKey {
    PatchKey(root:m.worktree,path:m.reading.path,version:m.reading.version,head:m.reading.diffHead,ignore:m.ignoreSpaces)
  }
  func styled(_ line:PatchRow.Line,_ tint:Color) -> AttributedString {
    let out = NSMutableAttributedString(string:line.text)
    if let values = colors[line.patchLine] {
      let palette = GoInk.palette(scheme == .dark)
      var i = values.startIndex
      while i < values.endIndex {
        let v = values[i]
        var j = i+1
        while j < values.endIndex && values[j] == v {j += 1}
        if v > 0 {out.addAttribute(.foregroundColor,value:palette[Int(v)-1],range:NSRange(location:i-values.startIndex,length:j-i))}
        i = j
      }
    }
    if let span = layout.spans[line.patchLine] {
      out.addAttribute(.backgroundColor,value:NSColor(tint.opacity(0.3)),range:span)
    }
    if line.noNewline {out.append(NSAttributedString(string:"  ↵ 末尾改行なし",attributes:[.foregroundColor:NSColor.secondaryLabelColor]))}
    return AttributedString(out)
  }
  func cell(_ line:PatchRow.Line?, _ sign:String,_ tint:Color,_ width:CGFloat) -> some View {
    HStack(spacing:5) {
      if let line {
        Text(String(line.number)).foregroundStyle(.secondary).frame(width:68,alignment:.trailing)
        Text(sign).foregroundStyle(tint == .clear ? .secondary : tint)
        Text(styled(line,tint)).fixedSize().textSelection(.enabled)
      } else {Text(" ")}
    }.font(.system(.body,design:.monospaced)).padding(.vertical,3)
      .frame(minWidth:width,alignment:.leading).background(tint.opacity(0.12))
  }
  func half(_ line:PatchRow.Line?, _ sign:String, _ color:Color, _ viewport:CGFloat) -> some View {
    cell(line,sign,color,viewport).fixedSize(horizontal:true,vertical:false)
      .offset(x:-horizontal).frame(width:viewport,alignment:.leading).clipped()
      .background(color.opacity(0.12))
  }

  @ViewBuilder func row(_ r:PatchRow,_ w:CGFloat) -> some View {
    if let title = r.header {
      Text(verbatim:title).font(.system(.caption,design:.monospaced)).padding(5).foregroundStyle(.secondary)
    } else if m.reading.wide {
      HStack(spacing:1) {
        half(r.left,r.changed ? "−":" ",r.changed ? .red:.clear,w)
        half(r.right,r.changed ? "+":" ",r.changed ? .green:.clear,w)
      }
    } else if r.changed {
      VStack(alignment:.leading,spacing:0) {
        if r.left != nil {cell(r.left,"−",.red,w)}
        if r.right != nil {cell(r.right,"+",.green,w)}
      }
    } else {cell(r.right," ",.clear,w)}
  }
  func move(_ step:Int) {
    let list = layout.hunks
    guard !list.isEmpty else {return}
    let now = anchor ?? m.reading.diffFocus
    anchor = step > 0 ? list.first{$0 > now} ?? list.first : list.last{$0 < now} ?? list.last
  }
  var body:some View {
    VStack {
      HStack {
        Button("前の変更",systemImage:"chevron.up"){move(-1)}.labelStyle(.iconOnly)
        Button("次の変更",systemImage:"chevron.down"){move(1)}.labelStyle(.iconOnly)
        Text("\(layout.hunks.count) 箇所")
        Spacer()
        Toggle("変更のみ",isOn:$fold)
        Toggle("空白無視",isOn:Binding(get:{m.ignoreSpaces},set:{value in
          m.interacted()
          m.request("show_diff",["path":m.reading.path,"ignore":value])
        })).disabled(!m.features.contains("patch") || m.reading.path.isEmpty)
      }.toggleStyle(.checkbox)
      if loaded != key {ProgressView()}
      else if layout.rows.isEmpty {
        ScrollView { Text(verbatim:m.reading.text.isEmpty ? "差分なし" : m.reading.text).textSelection(.enabled) }
      } else {
        if m.reading.wide { HStack {Text("変更前 · HEAD"); Spacer(); Text("変更後 · 作業ツリー")} }
        GeometryReader { geo in
          let base = (geo.size.width-1)/(m.reading.wide ? 2:1)
          let width = max(base,CGFloat(layout.maxWidth)*NSFont.systemFontSize*0.65+110)
          ScrollView([.vertical,.horizontal]) {
            LazyVStack(alignment:.leading,spacing:0) {
              ForEach(layout.rows.indices,id:\.self) { i in
                let r = layout.rows[i]
                if !fold || r.changed || r.header != nil {
                  row(r,m.reading.wide ? base:width)
                    .offset(x:m.reading.wide && r.header == nil ? horizontal:0)
                    .frame(minWidth:m.reading.wide ? width+base+1:width,alignment:.leading).id(i)
                }
              }
            }.scrollTargetLayout()
          }.scrollPosition(id:$anchor,anchor:.topLeading)
            .onScrollGeometryChange(for:CGFloat.self) { $0.contentOffset.x } action: { _,x in horizontal = x }
            .onDisappear {m.gesture("SplitDiff",active:false)}.onScrollPhaseChange { _,phase in m.gesture("SplitDiff",active:phase == .interacting || phase == .decelerating) }
            .onChange(of:anchor) { _,v in if let v {m.reading.diffFocus = v} }
        }
      }
    }.task(id:key) {
      let stamp = key
      guard stamp != loaded else {return}
      let text = m.reading.text
      let result = await Task.detached {PatchLayout(text)}.value
      guard !Task.isCancelled, stamp == key else {return}
      colors = [:]; layout = result; loaded = stamp
      anchor = min(m.reading.diffFocus,max(0,result.rows.count-1))
      #if TAKT_SYNTAX
      var ink = [Int:ArraySlice<UInt8>]()
      for side in [false,true] {
        let lines = result.rows.compactMap {side ? $0.right : $0.left}
        let value = await InkStore.shared.read(lines.map(\.text).joined(separator:"\n"),ext:(stamp.path as NSString).pathExtension.lowercased(),key:"diff:\(stamp):\(side)")
        guard !Task.isCancelled, key == stamp else {return}
        var offset = 0
        for line in lines {
          let end = offset + line.text.utf16.count
          if end <= value.colors.count {ink[line.patchLine] = value.colors[offset..<end]}
          offset = end+1
        }
      }
      colors = ink
      #endif
    }
  }
}
