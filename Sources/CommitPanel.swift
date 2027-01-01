import SwiftUI

struct CommitPanel:View {
    let rex:Rex
    let target:CommitTarget
    let accent:Color
    let codeSize:Double
    let completed:(String)->Void
    @Environment(\.dismiss) private var dismiss
    @LocalState private var review:CommitReview?
    @LocalState private var selection:TextSelection?
    @LocalState private var message = ""
    @LocalState private var errorText = ""
    @LocalState private var submitting = false
    @LocalState private var attempted = false
    @LocalState private var confirming = false
    @StateObject private var speech = Dictation()
    @LocalState private var listening = false
    private func commit(_ reviewed:CommitReview) {
        guard !attempted,!listening,let approved = CommitMessage.validated(message) else {return}
        attempted = true
        submitting = true
        Task {
            do {
                let id = try await rex.applyCommit(reviewed,target:target,message:approved)
                completed(id)
                dismiss()
            } catch {
                errorText = "中止または結果不明です。Git の履歴を確認してください。自動で再実行しません。"
            }
            submitting = false
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Label("ステージ済みの変更をコミット",systemImage:"checkmark.seal").font(.headline)
            Text(verbatim:(target.folder?.label ?? "この Mac")+" · "+target.root.path).lineLimit(2).textSelection(.enabled)
            if let review {
                Text(verbatim:String(review.branch.dropFirst(11))+" · "+review.baseLabel(staging:false)+" · "+review.author).font(.callout)
                DisclosureGroup("対象ファイル · \(review.files.count)件"){
                    ScrollView {Text(verbatim:review.files.joined(separator:"\n")).textSelection(.enabled)}.frame(maxHeight:60)
                }
                SourceReader(text:review.patch,diff:true,size:codeSize,accent:accent,selection:$selection)
                    .clipped().background(.secondary.opacity(0.06))
                TextField("コミットメッセージ",text:$message,axis:.vertical).lineLimit(1...4).disabled(attempted || listening)
                CommitVoiceControls(speech:speech,listening:$listening,message:$message,attempted:attempted || confirming)
            } else if errorText.isEmpty {ProgressView()}
            if !errorText.isEmpty {Text(errorText).foregroundStyle(.orange).textSelection(.enabled)}
            HStack {
                if !listening {
                    Button("閉じる"){dismiss()}.disabled(submitting).keyboardShortcut(.cancelAction)
                }
                Spacer()
                if submitting {ProgressView().controlSize(.small)}
                if let review {
                    Button("コミットを確認"){confirming = true}
                        .keyboardShortcut(.return,modifiers:.command)
                        .disabled(attempted || listening || CommitMessage.validated(message) == nil)
                        .alert("この差分をコミットしますか？",isPresented:$confirming) {
                            Button("キャンセル",role:.cancel){}
                            Button("コミットする"){commit(review)}
                        } message:{Text(verbatim:review.branch+" · \(review.files.count)件\n"+(CommitMessage.validated(message) ?? ""))}
                }
            }
        }.padding(20).frame(width:620,height:510).interactiveDismissDisabled(submitting)
        .task {
            do {
                review = try await rex.reviewCommit(target)
                #if APP_RESTART_TEST
                if RestartFixture.phase == "edit",target.root == RestartFixture.root {
                    listening = true
                    speech.transcript = "数値を八に変更"
                    speech.complete("確定",final:true)
                }
                #endif
            }
            catch {errorText = "ステージ済みの差分を取得できません。リポジトリのルート、ブランチ、Git の設定を確認してください。"}
        }
    }
}


struct CommitVoiceControls:View {
    @ObservedObject var speech:Dictation
    @Binding var listening:Bool
    @Binding var message:String
    let attempted:Bool
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                if listening {
                    if speech.recording {
                        Button("録音を終了",systemImage:"stop.fill"){speech.finish()}
                    } else if speech.finalized {
                        let next = CommitMessage.appending(speech.transcript,to:message,finalized:true)
                        Button(message.isEmpty ? "反映" : "追記",action:applyTranscript)
                            .keyboardShortcut("e",modifiers:[.control,.command])
                            .disabled(attempted || next == nil)
                            .help("文字起こしをメッセージに追加（⌃⌘E）")
                        if next == nil {Text("空欄または4096バイト超過").foregroundStyle(.orange)}
                    }
                    Button("取り消す"){stopListening()}.keyboardShortcut(.cancelAction)
                    Text(speech.status).font(.caption).lineLimit(2)
                } else {
                    Button("音声入力",systemImage:"mic"){begin()}.disabled(attempted)
                    Text("未ステージの変更は含めません。Push は行いません。").font(.caption).foregroundStyle(.secondary)
                }
            }
            if listening && !speech.displayText.isEmpty {
                ScrollView {Text(verbatim:speech.displayText).frame(maxWidth:.infinity,alignment:.leading)}
                    .frame(height:44)
            }
        }
        .background {
            HoldInput(active:listening && !speech.finishing && !speech.finalized,
                      ready:!attempted && !listening && !speech.busy,
                      start:begin,finish:endPress,cancel:stopListening)
        }
        .onDisappear{stopListening()}
    }
    func applyTranscript() {
        guard listening,!attempted,!speech.busy,speech.finalized,
              let next = CommitMessage.appending(speech.transcript,to:message,finalized:true) else {return}
        message = next
        stopListening()
    }
    func begin() {
        guard !attempted,!listening,!speech.busy else {return}
        listening = true
        speech.requestStart()
    }
    func endPress() {
        guard listening,!speech.finishing,!speech.finalized else {return}
        if speech.recording {speech.finish()}
        else if speech.busy || speech.status.isEmpty {stopListening()}
    }
    func stopListening() {
        listening = false
        speech.cancel()
        speech.transcript = ""
    }
}
