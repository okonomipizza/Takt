import SwiftUI

struct SSHSheet: Identifiable {
  let id = UUID()
  let host: String
  var space: Model.EmptyWorkspace? = nil
}

struct SSHFolderPicker: View {
  @StateObject private var browser = FolderBrowser()
  let knownHost: String
  @LocalState private var destination = ""
  @LocalState private var hidden = false
  @Environment(\.dismiss) private var dismiss
  @LocalState private var create = false
  @LocalState private var name = ""
  let select: (SSHProject) -> Void
  var body: some View {
    let host = knownHost.isEmpty ? destination.trimmingCharacters(in:.whitespacesAndNewlines)
      .replacing(/^ssh[ \t]+/, with: "") : knownHost
    let target = SSHProject(destination:host,root:"/")
    VStack(alignment:.leading,spacing:14) {
      Label("SSH ワークスペース",systemImage:"network").font(.headline)
      if browser.host.isEmpty && knownHost.isEmpty {
        TextField("user@host または SSH の別名",text:$destination)
        Text("接続先のホームからフォルダを選択します。プロジェクトを開くには ~/.local/bin/takt-reader が必要です。").font(.caption).foregroundStyle(.secondary)
      } else {
        HStack {
          Label(host,systemImage:"server.rack").lineLimit(1)
          Spacer()
          if knownHost.isEmpty { Button("接続先を変更") { create = false; name = ""; browser.stop() } }
        }
        if !browser.path.isEmpty {
          HStack {
            Button { browser.visit("") } label: { Image(systemName:"house") }.help("ホーム")
            Button { browser.visit((browser.path as NSString).deletingLastPathComponent) } label: { Image(systemName:"arrow.up") }.disabled(browser.path=="/").help("親フォルダ")
            Text(verbatim:browser.path).lineLimit(1).truncationMode(.middle).help(browser.path)
          }.disabled(browser.busy)
          let names = browser.folders.filter { hidden || !$0.hasPrefix(".") }
          ScrollView {
            LazyVStack(spacing:0) {
              if names.isEmpty { Text("サブフォルダなし").foregroundStyle(.secondary).padding() }
              ForEach(names,id:\.self) { name in
                Button { browser.visit((browser.path == "/" ? "" : browser.path)+"/"+name) } label: {
                  HStack {
                    Image(systemName:"folder").foregroundStyle(Color.accentColor)
                    Text(verbatim:name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
                  }.padding(8).contentShape(Rectangle())
                }.buttonStyle(.plain)
              }
            }
          }.frame(height:240).background(.quaternary,in:RoundedRectangle(cornerRadius:12)).disabled(browser.busy).id(browser.path)
          HStack {
            Button {
              create.toggle()
              browser.error = ""
            } label: {
              Label(create ? "既存のフォルダを使う" : "新規フォルダ…",
                    systemImage:create ? "chevron.left" : "folder.badge.plus")
            }.buttonStyle(.plain).foregroundStyle(.secondary).disabled(browser.busy)
            Spacer()
            Toggle("隠しフォルダを表示",isOn:$hidden)
          }.font(.callout)
          if create {
            TextField("新しいフォルダ名",text:$name).disabled(browser.busy)
          }
        }
        if browser.busy { HStack { ProgressView().controlSize(.small); Text(browser.path.isEmpty ? "接続中 · 必要ならセキュリティキーにタッチ" : "読み込み中…") } }
      }
      if !browser.error.isEmpty { Text(browser.error).foregroundStyle(.red).font(.caption) }
      HStack {
        Spacer()
        Button("キャンセル") { dismiss() }.keyboardShortcut(.cancelAction)
        if browser.host.isEmpty {
          Button(knownHost.isEmpty ? "接続" : "再接続") { browser.connect(target) }.disabled(!target.valid).keyboardShortcut(.defaultAction)
        } else {
          if create {
            Button("ここに作成して開く") {
              browser.create(name) { root in
                let project = SSHProject(destination:host,root:root)
                browser.stop()
                dismiss()
                select(project)
              }
            }.disabled(browser.busy || browser.path.isEmpty || !FolderBrowser.validName(name)).keyboardShortcut(.defaultAction)
          } else { Button("このフォルダを開く") {
            let project = SSHProject(destination:browser.host,root:browser.path)
            browser.stop()
            dismiss()
            select(project)
          }.disabled(browser.busy || browser.path.isEmpty).keyboardShortcut(.defaultAction) }
        }
      }
    }.padding(20).frame(width:440).onAppear { if !knownHost.isEmpty { browser.connect(target) } }.onDisappear { browser.stop() }
  }
}
