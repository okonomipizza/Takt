import SwiftUI

extension Reader {
  @ToolbarContentBuilder var readerToolbar: some ToolbarContent {
    if !m.reading.wide {
      ToolbarItemGroup(placement:.navigation) {
        Button("ファイル",systemImage:"sidebar.left") { sidebar.toggle() }
          .keyboardShortcut("e",modifiers:[.command,.option]).help("ワークスペースとファイル")
        if !compactWindow {
        Button("戻る",systemImage:"chevron.left") { m.navigate(forward:false) }
          .keyboardShortcut("[").disabled(m.trail.back.isEmpty).help("閲覧履歴を戻る")
        Button("進む",systemImage:"chevron.right") { m.navigate(forward:true) }
          .keyboardShortcut("]").disabled(m.trail.forward.isEmpty).help("閲覧履歴を進む")
        }
      }
      ToolbarItem(placement:.principal) {
        Picker("表示",selection:Binding(get:{m.reading.tab},set:{m.switchTab($0)})) {
          ForEach(ReaderTab.allCases,id:\.self) { Text($0.title).tag($0) }
        }.pickerStyle(.segmented).labelsHidden().fixedSize()
      }
    }
    if !compactWindow || m.remote != nil {
    ToolbarItem(placement:.primaryAction) {
      HStack(spacing:4) {
        if let project = m.remote {
          Image(systemName:"network").accessibilityLabel("SSH " + project.destination)
        }
        if !compactWindow { WorkspaceLocation(branch:m.branch,path:m.reading.path.isEmpty ? m.workspace : m.reading.path)
          .id(branchQuery).frame(minWidth:46,idealWidth:175,maxWidth:340) }
      }.help([m.remote?.destination ?? "この Mac",m.workspace,m.reading.path].joined(separator:"\n"))
    }
    }
    if !m.links.isEmpty && m.reading.tab == .code { ToolbarItem { linkMenu } }
    ToolbarItem {
      Menu("検索",systemImage:"magnifyingglass") {
        if compactWindow {
          Text(m.remote?.destination ?? "この Mac")
          Text(m.branch ?? "")
          Text(m.workspace + "/" + m.reading.path)
          Button("戻る") { m.navigate(forward:false) }.keyboardShortcut("[").disabled(m.trail.back.isEmpty)
          Button("進む") { m.navigate(forward:true) }.keyboardShortcut("]").disabled(m.trail.forward.isEmpty)
        }
        if !m.reading.path.isEmpty && m.reading.tab != .diagram {
          Button("再読み込み") {m.reloadDocument()}.keyboardShortcut("r")
        }
        ForEach(Lookup.allCases,id:\.self) { item in
          Button(item.rawValue) { m.beginLookup(item) }
            .keyboardShortcut(item.key,modifiers:item.modifiers)
            .disabled(!item.remote && (m.reading.tab != .code || (item == .symbol && m.symbols.isEmpty)))
        }
        Divider()
        Toggle("宣言を上部に固定",isOn:$sticky)
      }.menuIndicator(.hidden)
    }
    ToolbarItem(placement:.primaryAction) { followMenu }
    if m.reading.tab == .diff {
      ToolbarItem(placement:.primaryAction) {
        Button(m.reading.wide ? "元に戻す" : "左右に拡大",
               systemImage:m.reading.wide ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
          m.reading.wide.toggle()
        }
      }
    }
  }

  @ViewBuilder var notices: some View {
    if m.process.executableURL == nil {
      Button("フォルダを選択") { m.choose { showingFiles = true } }
    }
    if let warning = m.saveWarning {
      Button(warning + " · 再試行") { m.save() }.buttonStyle(.link)
    }
    if let warning = m.watchWarning {
      HStack {
        Text(warning)
        Button("更新を表示") { m.reloadDocument() }
      }
    }
    if let text = m.navigationNotice {
      HStack { Text(text); Button("閉じる"){ m.navigationNotice = nil } }
    }
    if m.status != "接続済み" && !m.status.isEmpty && !(m.disconnected && m.remote != nil) {
      Text(m.status).font(.callout).textSelection(.enabled).lineLimit(2)
    }
    if m.reading.share {
      HStack {
        Label("共有中 · " + m.thread, systemImage:"link").truncationMode(.middle).lineLimit(1)
        Text(m.rangeLabel)
        Button("共有解除") { m.reading.share = false }.buttonStyle(.link)
      }.foregroundStyle(Color.accentColor)
    }
  }

  @ViewBuilder var selectionTools: some View {
    if m.reading.tab == .code, m.manualSelection, m.range != nil {
      HStack {
        Text(m.rangeLabel).monospacedDigit()
        Button("コピー") { m.copySelection() }
        if m.reading.share { Button("解除") {m.reading.share = false} } else {
          Button("範囲を共有") { m.reading.share = true }.disabled(m.watchWarning != nil || m.disconnected)
            .help("この会話にパス・行範囲と版のみを共有")
            .keyboardShortcut("s",modifiers:[.command,.shift])
        }
        if m.reading.path.hasSuffix(".go") { Button("定義へ") { m.definition() }.keyboardShortcut("d",modifiers:[.command,.option]) }
        Button("閉じる",systemImage:"xmark") { m.manualSelection = false }.labelStyle(.iconOnly)
      }.buttonStyle(.borderless).padding(10).glassEffect().padding(8)
    }
  }
}

extension Model {
  var rangeLabel:String {
    guard let lines = range else { return "" }
    return lines[0] == lines[1] ? "\(lines[0])行" : "\(lines[0])–\(lines[1])行"
  }

  func copySelection() {
    guard case .selection(let r) = reading.selection?.indices else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(String(reading.text[r]), forType:.string)
  }

  func definition(_ offset:Int? = nil, preview:Bool = false) {
    guard reading.tab == .code, reading.path.hasSuffix(".go") else {return}
    guard features.contains("definition") else {status = "作業ホストの takt-reader を更新してください";return}
    let start:Int
    if let offset {start = offset}
    else if case .selection(let r) = reading.selection?.indices {start = NSRange(r,in:reading.text).location}
    else {return}
    let lines = LineIndex(reading.text)
    let i = lines.line(at:start)
    guard lines.starts.indices.contains(i), start < lines.length else {return}
    let col = (reading.text as NSString).substring(with:NSRange(location:lines.starts[i],length:start-lines.starts[i])).utf8.count+1
    interacted()
    peek = nil
    request("resolve_symbol", ["path":reading.path, "line":i+1, "column":col,"preview":preview,"originVersion":reading.version])
  }

  func openDefinition(_ hit:Hit, id:String? = nil) {
    guard let v = hit.version else {return}
    peek = nil
    request("show_code",["path":hit.path,"line":hit.line,"expected":v,
             "origin":reading.path,"originVersion":reading.version],continuing:id)
  }
}
