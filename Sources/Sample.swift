import SwiftUI

struct Sample {
    static let titles = ["曲送りの修正","空のキューの挙動","再生位置への影響","テストの観点"]
    static let questions = ["最後の曲でスキップしても、曲が消えないようにして。","次の曲がないときは？","再生位置も維持される？","何をテストしたらいい？"]
    static let answers = ["次の曲があるときだけ current を更新しました。キューが空の場合も、再生中の曲は残ります。プレイヤーの試作画面で、最後の曲からスキップしてみてください。","queue.pop() が nil なら、guard で処理を終えます。current はそのままです。","この関数では再生位置を変更しません。再生側の実装も確認しましょう。","空のキューで現在の曲を保持することと、曲があれば一曲進むことを確認します。"]
    static let before = """
    final class Player {
      var current: Track?
      var queue = Queue()

      func skip() {
        current = queue.pop()
      }
    }
    """
    static let after = before.replacingOccurrences(of:"    current = queue.pop()",with:"    guard let next = queue.pop()\n      else { return }\n    current = next")
    static let patch = before.replacingOccurrences(of:"    current = queue.pop()",with:"−   current = queue.pop()\n+   guard let next = queue.pop()\n+     else { return }\n+   current = next").replacingOccurrences(of:"−",with:"-")
}

struct DemoConversation: View {
    let bodySize:Double
    let accent: Color
    @Binding var tab:Int
    @Binding var branch:Int
    @LocalState private var folded = Set<Int>()
    @LocalState private var phase = 0
    @LocalState private var merged = ""
    @LocalState private var merging = false
    @LocalState private var forward = true
    @Environment(\.accessibilityReduceMotion) var reduce
    func move(_ id:Int) {
        forward = id > branch
        folded.remove(0)
        if id == 2 { folded.remove(1) }
        withAnimation(reduce ? nil : .easeInOut(duration:0.32)) { branch = id }
    }
    func row(_ n:Int,depth:Int) -> some View {
        HStack(spacing:4) {
            if n < 2 {
                Button { if folded.contains(n) {folded.remove(n)} else {folded.insert(n)} } label: {
                    Image(systemName:folded.contains(n) ? "chevron.right":"chevron.down").font(.caption2).frame(width:18,height:25)
                }
            } else { Color.clear.frame(width:18,height:1) }
            Button {move(n)} label: {
                HStack {
                    if branch == n {Image(systemName:"smallcircle.filled.circle")}
                    Text(Sample.titles[n]).lineLimit(2)
                    Spacer()
                    Text(n==0 ? "メイン" : n==1 ? "1 件" : "").font(.caption).foregroundStyle(.secondary)
                }.padding(.horizontal,10).frame(minHeight:33).contentShape(Rectangle())
            }.foregroundStyle(branch == n ? accent : .primary)
                .background { if branch == n {Color.clear.lens(10)} }
        }.padding(.leading,CGFloat(depth)*25)
    }
    var body:some View {
        VStack(spacing:0) {
            VStack(spacing:0) {
                row(0,depth:0)
                if !folded.contains(0) {
                    row(1,depth:1)
                    if !folded.contains(1) { row(2,depth:2) }
                    row(3,depth:1)
                }
            }.padding(9).lens(13)
            ScrollView {
                VStack(alignment:.leading,spacing:19) {
                    Text(Sample.questions[branch]).padding(15).background(.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:18))
                        .padding(.leading,24).frame(maxWidth:.infinity,alignment:.trailing)
                    Label { Text(branch==0 ? "Codex" : "Pi · DeepSeek").fontWeight(.semibold) } icon: {Image(systemName:"sparkle").foregroundStyle(accent)}
                    Text(Sample.answers[branch]).lineSpacing(7).textSelection(.enabled)
                    if branch == 0 {
                        if !merged.isEmpty { Text("↳ "+merged).foregroundStyle(.secondary) }
                        Button {tab = 3} label:{
                            HStack {Image(systemName:"rectangle.split.2x1"); Text("プレビューを開く"); Spacer(); Image(systemName:"arrow.up.right")}
                                .padding(13).background(accent.opacity(0.12),in:RoundedRectangle(cornerRadius:13))
                        }.foregroundStyle(accent)
                        HStack {
                            Button("Player.swift   +3 −1"){tab=1}.padding(9).lens().foregroundStyle(accent)
                            Button("↳ 分岐して質問"){ move(1) }
                        }
                    } else {
                        HStack {
                            Button("← 戻る"){move(branch == 2 ? 1 : 0)}
                            Spacer()
                            Button("メインに合流"){merging=true}.padding(9).lens()
                        }
                    }
                }.font(.system(size:bodySize+1)).padding(.horizontal,10).padding(.vertical,20)
                    .id(branch).transition(.asymmetric(insertion:.move(edge:forward ? .trailing:.leading),removal:.move(edge:forward ? .leading:.trailing)))
            }.clipped()
            VStack(spacing:13) {
                Pulse(accent:accent,feedback:.example(phase))
                HStack {
                    Text(Sample.titles[branch]).lineLimit(1)
                    Spacer()
                    Menu("状態デモ　"+Pulse.labels[phase]) {
                        ForEach(Pulse.labels.indices,id:\.self) { i in Button(Pulse.labels[i]){phase=i} }
                    }.menuStyle(.borderlessButton).fixedSize()
                }.font(.caption).foregroundStyle(.secondary)
            }.padding(15).lens(16)
        }.padding(10).buttonStyle(.plain)
        .confirmationDialog("メインに追加しますか？",isPresented:$merging) {
            Button("デモ内で合流"){merged=Sample.answers[branch];move(0)}
        } message:{Text(Sample.answers[branch])}
    }
}

struct DemoReader:View {
    let bodySize:Double
    let accent:Color
    let size:Double
    @Binding var tab:Int
    @Binding var branch:Int
    @Binding var wide:Bool
    @LocalState private var terminal = true
    @LocalState private var last = true
    @LocalState private var notice = ""
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            ScrollView(.horizontal,showsIndicators:false) { HStack(spacing:1) {
                ForEach(0..<4,id:\.self){ i in
                    Button {tab = i} label:{
                        Text(["コード","Diff","図解","Preview"][i]).padding(.vertical,8).padding(.horizontal,7)
                            .foregroundStyle(tab == i ? accent : .primary)
                            .background {if tab == i {RoundedRectangle(cornerRadius:10).fill(.black.opacity(0.22))}}
                    }
                }
                if tab == 1 { Button {wide=true} label: {if bodySize > 15 {Image(systemName:"arrow.up.left.and.arrow.down.right")} else {Text("⤢ 拡大")}}.help("拡大").foregroundStyle(accent).padding(7).lens(10) }
            }.font(.system(size:bodySize)).padding(4).lens(14) }.fixedSize(horizontal:false,vertical:true)
            Text("Sources   ›   Player.swift   ›   skip()").foregroundStyle(.secondary).font(.callout).padding(.leading,5)
            if tab < 2 {
                CodeSheet(text:tab == 0 ? Sample.after : Sample.patch,diff:tab==1,size:size,accent:accent)
                    .frame(maxHeight:290)
                Button("↳ 6–8 行目を質問"){branch=1}.padding(10).foregroundStyle(accent).lens()
            } else if tab == 2 {
                VStack(spacing:12) {
                    Text("Player.skip()").padding(12).lens()
                    Image(systemName:"arrow.down")
                    Button("queue.pop()"){tab=0}.padding(12).lens()
                    Text("↙　　　　　　↘")
                    HStack {Text("次の曲へ").padding(12).lens(); Text("空なら維持").padding(12).lens()}
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                VStack(spacing:17) {
                    Image(systemName:"waveform").font(.system(size:64)).foregroundStyle(.white)
                        .frame(width:148,height:148).background(LinearGradient(colors:[.indigo,.orange,.purple],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:16))
                    Text(last ? "Afterglow" : "First Light").font(.title.bold())
                    HStack(spacing:28) {
                        Button("前の曲",systemImage:"backward.end.fill"){last=false;notice=""}
                        Button("次の曲",systemImage:"forward.end.fill"){notice=last ? "最後の曲を維持しました" : "";last=true}
                    }.font(.title2).labelStyle(.iconOnly)
                    Text(notice).font(.caption)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
            Spacer(minLength:0)
            VStack(alignment:.leading,spacing:10) {
                Button {terminal.toggle()} label:{
                    HStack {
                        Image(systemName:terminal ? "chevron.down":"chevron.right").font(.caption2)
                        Text("Terminal")
                        Text("✓ 8 passed").foregroundStyle(Color.mint)
                    }
                }
                if terminal {Text("$ swift test");Text("✓ testSkipEmptyQueue")}
            }.font(.system(size:bodySize,design:.monospaced)).padding(14).frame(maxWidth:.infinity,alignment:.leading)
                .background(.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:15))
        }.padding(11).buttonStyle(.plain)
    }
}
