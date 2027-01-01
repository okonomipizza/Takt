import SwiftUI

struct StagePanel:View {
    let rex:Rex
    let target:CommitTarget
    let accent:Color
    let codeSize:Double
    let completed:()->Void
    @Environment(\.dismiss) private var dismiss
    @LocalState private var review:CommitReview?
    @LocalState private var selection:TextSelection?
    @LocalState private var failure = ""
    @LocalState private var applying = false

    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Label("ステージする変更",systemImage:"plus.square").font(.headline)
            Text(verbatim:(target.folder?.label ?? "この Mac")+" · "+target.root.path).lineLimit(2)
            if let review {
                Text(verbatim:String(review.branch.dropFirst(11))+" · "+review.baseLabel(staging:true)).font(.callout)
                ScrollView {
                    Text(verbatim:review.files.joined(separator:"\n")).font(.body.monospaced())
                        .frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
                }.frame(maxHeight:64)
                SourceReader(text:review.patch,diff:true,size:codeSize,accent:accent,selection:$selection)
                    .clipped().background(.secondary.opacity(0.06))
                Text("選んだファイルの未ステージの変更をすべて追加します。コミットは行いません。")
                    .font(.callout).foregroundStyle(.secondary)
            } else if failure.isEmpty {ProgressView()}
            if !failure.isEmpty {Text(failure).foregroundStyle(.orange)}
            HStack {
                Button("閉じる"){dismiss()}.keyboardShortcut(.cancelAction).disabled(applying)
                Spacer()
                if applying {ProgressView().controlSize(.small)}
                if let review {
                    Button("\(review.files.count)件をステージする"){
                        guard !applying,failure.isEmpty else {return}
                        applying = true
                        Task {
                            do {
                                try await rex.applyStage(review,target:target)
                                completed()
                                dismiss()
                            } catch {
                                failure = "変更を検出したか、処理結果が不明です。Git の状態を確認してください。"
                            }
                            applying = false
                        }
                    }
                    .keyboardShortcut(.return,modifiers:[.control,.shift,.command])
                    .help("表示中の変更をステージ（⌃⇧⌘Return）")
                    .disabled(applying || !failure.isEmpty)
                }
            }
        }.padding(20).frame(width:620,height:440).interactiveDismissDisabled(applying)
        .task {
            do {review = try await rex.reviewStage(target)}
            catch {failure = "対象の差分を確認できません。未ステージのテキスト変更を選択してください。"}
        }
    }
}
