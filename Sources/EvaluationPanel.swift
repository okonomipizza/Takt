import SwiftUI
import AppKit

struct EvaluationPanel:View {
    let item:Artifact
    let version:VisualVersion
    @Binding var comment:String
    @Binding var radius:Double
    @Binding var tint:PreviewTint
    let revise:(String,String)->Void
    @AppStorage("jev.model") private var model = "jev-latest"
    @AppStorage("jev.evaluate") private var enabled = false
    @LocalState private var saved:VisualVersion.Saved?
    @LocalState private var message = ""
    @LocalState private var confirm = false
    @LocalState private var state = ""
    @LocalState private var confirmedAppearance:Evaluation.Appearance?
    @StateObject private var evaluation = JevOperation()
    private var waiting:Bool {evaluation.waiting}

    private var draft:VisualVersion.Draft {.init(comment:comment,radius:radius,tint:tint)}
    private func flush() {
        guard let saved else {return}
        do {
            if try version.autosave(draft,after:saved) {
                self.saved = try version.read()
                message = "この Mac に自動保存しました。"
            }
        } catch {message = error.localizedDescription}
    }

    private func save(_ score:Evaluation? = nil,evaluated:Evaluation.Appearance? = nil) {
        do {
            try version.update(comment:comment,radius:radius,tint:tint,score:score,evaluated:evaluated,model:model,expected:saved)
            saved = try version.read()
            message = score == nil ? "下書きを保存しました。":"評価を保存しました。"
        } catch {message=error.localizedDescription}
    }
    private func evaluate(_ payload:Data) {
        guard let appearance = confirmedAppearance else {return}
        let selected = model,confirmed = state
        message = ""
        evaluation.start(work:{
            return try Evaluation.parse(await JevClient().request(body:payload))
        },success:{score in
            guard enabled,selected == model,state == confirmed else {return}
            save(score,evaluated:appearance)
        },failure:{message=$0})
    }
    private func preview(_ source:VisualVersion.Saved) {
        do {
            let data = try JSONSerialization.data(withJSONObject:["依頼":source.prompt,"説明":source.explanation,
                "生成物":JSONSerialization.jsonObject(with:Data(try draft.applying(to:item).visualJSON().utf8))],options:[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes])
            state = String(decoding:data,as:UTF8.self)
            confirmedAppearance = draft.appearance
            confirm = true
        } catch {message=error.localizedDescription}
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            if let saved {
                HStack {
                    Button("下書きを保存"){save()}.disabled(waiting)
                    Spacer()
                    if waiting {
                        ProgressView().controlSize(.small)
                        Button("評価を中止"){evaluation.cancel();message="評価の待機を中止しました。"}
                    }
                    else if enabled {Button("Jev で評価…"){preview(saved)}}
                }
                if let score = saved.applicable(to:draft) {
                    Text(verbatim:"Jev 指定 · "+saved.model).font(.caption.monospaced())
                    if let receipt = score.receipt {
                        Text(verbatim:receipt.summary).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                    }
                    ForEach(Evaluation.checks,id:\.0){ key,title,_ in
                        if let answer = score.answers[key] {
                            HStack {
                                Text(title)
                                Spacer()
                                Text(answer.choice == .pass ? "適合":answer.choice == .revise ? "要修正":"判定保留")
                                Text(answer.confidence,format:.percent.precision(.fractionLength(0))).monospacedDigit()
                            }.font(.callout)
                        }
                    }
                } else if let previous = saved.score {
                    VStack(alignment:.leading,spacing:4) {
                        Text("現在のデザインは未評価").font(.callout.bold())
                        if let old = previous.evaluatedAppearance {
                            Text("前回の評価 · "+old.tint.label+" · 角丸 "+old.radius.formatted()+" pt")
                        } else {
                            Text("前回の評価には配色と角丸の記録がありません。")
                        }
                        Text("前回の指摘は修正依頼に含めません。")
                    }.font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(enabled ? "Jev 未評価":"未評価 · 設定の Jev API で有効にできます").font(.caption).foregroundStyle(.secondary)
                }
                Button(saved.agent+" への修正依頼を下書き") {
                    do {
                        revise(saved.agent,try draft.revision(for:item,after:saved))
                    } catch {message=error.localizedDescription}
                }.disabled(waiting || (comment.isEmpty && (saved.applicable(to:draft)?.revisions ?? []).isEmpty && radius == Double(item.previewRadius ?? 14) && tint == (item.previewTint ?? .app)))
            }
            if !message.isEmpty {Text(message).font(.caption).textSelection(.enabled)}
        }
        .task(id:draft) {
            do {try await Task.sleep(for:.milliseconds(450))} catch {return}
            guard !Task.isCancelled else {return}
            flush()
        }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)){_ in flush()}
        .onDisappear {evaluation.cancel();flush()}.onAppear {
            do {
                let value = try version.read()
                saved = value;comment = value.comment;radius = value.radius;tint = value.tint
            } catch {message=error.localizedDescription}
        }.sheet(isPresented:$confirm) {
            EvaluationConfirmation(model:model,state:state,enabled:enabled,cancel:{confirm=false},send:{data in
                confirm=false
                evaluate(data)
            })
        }
    }
}

struct EvaluationConfirmation:View {
    let model,state:String
    let enabled:Bool
    let cancel:()->Void
    let send:(Data)->Void
    @LocalState var raw = false

    var body:some View {
        let data = try? Evaluation.payload(model:model,state:state)
        VStack(alignment:.leading,spacing:13) {
            Text("Jev に評価を依頼").font(.title2.bold())
            Text(verbatim:"POST "+JevClient.classificationURL).font(.callout.monospaced()).textSelection(.enabled)
            Text(verbatim:"モデル · "+model)
            Text("依頼文・説明・生成物にコードやパスが含まれる場合があります。画面画像は送りません。利用料がかかる場合があります。")
            Picker("表示",selection:$raw) {
                Text("評価対象").tag(false)
                Text("送信本文 · "+(data?.count ?? 0).formatted()+" B").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            Text(raw ? "評価基準を含む JSON です。認証ヘッダーは表示しません。":"依頼との一致、説明との整合、抜け、ラベルの明瞭さを確認します。")
                .font(.callout).foregroundStyle(.secondary)
            ScrollView {
                Text(verbatim:raw ? data.map{String(decoding:$0,as:UTF8.self)} ?? "" : state)
                    .font(.callout.monospaced()).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
            }.id(raw).padding(10).frame(height:220).background(.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:12))
            if data == nil {Text(state.utf8.count>96000 ? "評価対象が大きすぎます。":"モデル名を確認してください。").foregroundStyle(.orange)}
            HStack {
                Button("キャンセル",action:cancel).keyboardShortcut(.cancelAction)
                Spacer()
                Button("この内容を送信"){if let data {send(data)}}.disabled(!enabled || data == nil)
            }
        }.padding(22).frame(width:500)
    }
}
