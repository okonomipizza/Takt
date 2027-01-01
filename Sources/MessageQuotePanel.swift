import SwiftUI

struct MessageQuotePanel:View {
    let excerpt:MessageExcerpt
    let size:Double
    let accent:Color
    var fork:((ContextTray.Item)->Void)? = nil
    let apply:(ContextTray.Item)->Void
    @Environment(\.dismiss) private var dismiss
    @LocalState private var selection:TextSelection?
    private var range:Range<String.Index>? {
        if case .selection(let r) = selection?.indices,!r.isEmpty {return r}
        return nil
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Label("発言を引用 · "+excerpt.role,systemImage:"quote.bubble").font(.headline)
            if fork != nil {
                Text("途中の回答です。分岐すると元の質問から新しい会話を作り、引用を下書きに保存します。自動送信はしません。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            Text("本文をドラッグするか、行番号をクリックして選択できます。").foregroundStyle(.secondary)
            SourceReader(text:excerpt.text,diff:false,size:size,accent:accent,selection:$selection,prose:true)
                .clipped().padding(8).background(.secondary.opacity(0.07),in:RoundedRectangle(cornerRadius:12))
            let count = range.map{excerpt.text[$0].count} ?? excerpt.text.count
            HStack {
                Button("キャンセル"){dismiss()}.keyboardShortcut(.cancelAction)
                Spacer()
                Text(count > 4000 ? "先頭4,000文字を抜粋":"\(count)文字").font(.callout).foregroundStyle(.secondary)
                if let fork {
                    Button("分岐して引用"){
                        if let item = excerpt.quote(range) {fork(item);dismiss()}
                    }.disabled(excerpt.quote(range) == nil).keyboardShortcut("b",modifiers:[.command,.shift])
                }
                Button(range == nil ? "発言を引用":"選択範囲を引用"){
                    if let item = excerpt.quote(range) {apply(item);dismiss()}
                }.disabled(excerpt.quote(range) == nil).keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width:510,height:390)
    }
}
