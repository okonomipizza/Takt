import SwiftUI
import AVFoundation
import Speech

struct VoiceBar: View {
    let accent:Color
    let target:VoiceTarget
    let unavailable:Bool
    let feedback:VoiceFeedback
    #if TAKT_WHISPER
    @ObservedObject private var warm = WarmMic.shared
    #endif
    private var microphoneReady:Bool {
        #if TAKT_WHISPER
        warm.ready || speech.inputReady
        #else
        speech.inputReady
        #endif
    }
    private var signal:VoiceFeedback {
        var state = feedback
        state.recording = speech.recording && speech.inputReady
        return state
    }
    @Binding var locked:Bool
    let references:()->SpokenReferences?
    let finish:(VoiceTarget,DictationResult,SpokenReferences?)->Void
    @LocalState private var captured:SpokenReferences?
    @StateObject private var speech = Dictation()
    @LocalState private var pinned:VoiceTarget?
    @LocalState private var capture:Task<Void,Never>?

    @LocalState private var delivery:Task<Void,Never>?

    var preview:Binding<String>? = nil
    var enter:((VoiceTarget?)->Bool)? = nil
    @LocalState private var queued = false

    private func cancel() {
        queued = false
        preview?.wrappedValue = ""
        delivery?.cancel()
        delivery = nil
        capture?.cancel()
        capture = nil
        pinned = nil
        captured = nil
        speech.cancel()
        locked = false
    }
    private func beginHold() {
        guard !locked,!unavailable,!target.session.isEmpty else {speech.discardPress();return}
        captured = references()
        pinned = target
        locked = true
        capture = Task { @MainActor in
            guard !Task.isCancelled else {return}
            await speech.start()
        }
    }
    var body:some View {
        HStack {
            let cutting = speech.recording && microphoneReady
            let label = cutting ? "音声入力中" : microphoneReady ? "マイク接続済み" : "マイク未接続・準備中"
            Image(systemName:"mic.fill")
                .font(.system(size:15,weight:.medium))
                .foregroundStyle(cutting ? accent : microphoneReady ? Color.white : Color.gray)
                .shadow(color:cutting ? accent : .black.opacity(0.32),radius:cutting ? 6:1)
                .accessibilityLabel(label).help(label)
            Pulse(accent:accent,feedback:signal,volume:speech.volume,showIcons:false)
                .help("右⌘を200ms以上押しながら話す")
                .accessibilityLabel("音声入力 · 右⌘ 長押し")
                .accessibilityValue(locked ? speech.status : signal.labels.joined(separator:"、"))
            if locked {
                if !signal.recording {
                    ProgressView().controlSize(.small)
                    ViewThatFits(in:.horizontal) {
                        Text(speech.finishing ? "文字起こし中":"マイク接続中").fixedSize()
                        Text(speech.finishing ? "変換中":"接続中").fixedSize()
                    }.font(.caption).foregroundStyle(.secondary)
                }
                Button(action:cancel){Image(systemName:"xmark")}.buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction).help("取り消す")
            }
        }.background {
            HoldInput(active:locked && !speech.finishing,ready:!locked && !unavailable && !target.session.isEmpty,start:beginHold,finish:{
                if speech.recording {speech.finish()} else if !speech.finishing {cancel()}
            },cancel:cancel,conversation:true,prime:speech.prime,discard:speech.discardPress,enter:enter.map { submit in
                {
                    if locked {
                        if speech.finishing && pinned == target {queued = true}
                        return true
                    }
                    return submit(nil)
                }
            })
        }.task {await VoiceEngine.prepare()}
        .onChange(of:speech.displayText) { _,text in
            if locked,pinned == target,!text.isEmpty {preview?.wrappedValue = text}
        }
        .onReceive(speech.$busy.dropFirst()){active in
            guard !active,let old = pinned else {return}
            // $busy publishes before the state change. Keep the target locked until delivery.
            let result = speech.result
            delivery?.cancel()
            delivery = Task { @MainActor in
                guard !Task.isCancelled,pinned == old else {return}
                let context = captured
                captured = nil
                pinned = nil
                delivery = nil
                let send = queued && result.issue == nil && old == target
                queued = false
                locked = false
                finish(old,result,context)
                preview?.wrappedValue = ""
                if send,let text = try? old.appending(result.text,to:target) {
                    var expected = old
                    expected.draft = text
                    _ = enter?(expected)
                }
            }
        }.onChange(of:target.scope){_,scope in
            if let pinned,pinned.scope != scope {cancel()}
        }.onDisappear {cancel()}
    }
}

struct VoiceHelp:View {
    #if TAKT_WHISPER
    @AppStorage(VoiceEngine.turboPreference) private var turbo = false
    @AppStorage(WarmMic.preference) private var keepOpen = false
    #endif
    @AppStorage(VoiceEngine.preference) private var engine = VoiceEngine.whisper
    @AppStorage(HoldKey.preference) private var hold = 0
    @AppStorage(HoldKey.togglePreference) private var toggle = false
    @LocalState private var testing = false
    @LocalState private var audioTest = false
    @LocalState private var practice = false
    @AppStorage(Microphone.preference) private var uid = ""
    @LocalState private var inputs = InputInventory(devices:[],defaultID:nil)
    private func refresh() {
        let updated = InputInventory.read()
        if inputs != updated {inputs = updated}
    }
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            Text("音声入力").font(.headline)
            HStack {
                Picker("入力マイク",selection:$uid) {
                    Text(verbatim:inputs.label("")).tag("")
                    if !uid.isEmpty && inputs.input(uid) == nil {
                        Text("選択したマイクが未接続").tag(uid)
                    }
                    ForEach(inputs.devices) {device in Text(verbatim:device.name).tag(device.id)}
                }
                Button(action:refresh){Image(systemName:"arrow.clockwise")}.help("入力機器を再読み込み")
            }.task {await InputInventory.observe(refresh)}
            if !inputs.message.isEmpty {Text(inputs.message).foregroundStyle(.secondary)}
            Text("DJI Mic 3 などを指定すると、未接続時は録音しません。日本語の文字起こしはこの Mac で行います。").font(.callout)
            #if TAKT_WHISPER
            Picker("認識エンジン",selection:$engine) {
                Text("whisper.cpp").tag(VoiceEngine.whisper)
                Text("Apple Speech").tag(VoiceEngine.apple)
            }.pickerStyle(.segmented)
            .task(id:engine+String(turbo)) {await VoiceEngine.prepare()}
            if engine == VoiceEngine.apple {JapaneseAssetsPanel()}
            else {
                if VoiceEngine.turboInstalled {
                    Picker("モデル",selection:$turbo) {
                        Text("Small").tag(false)
                        Text("Large v3 Turbo").tag(true)
                    }.pickerStyle(.segmented)
                }
                Toggle("起動中はマイクの接続を維持",isOn:$keepOpen)
                Text(keepOpen ? "待機中は音声を破棄します。右⌘を押してからの音声だけを使い、短押しは破棄します。macOS のマイク表示は点灯します。" : "入力時にマイクを接続します。").font(.caption).foregroundStyle(.secondary)
                Label(turbo && VoiceEngine.turboInstalled ? "Large v3 Turbo · Q5_0 · 日本語" : "Small · Q5_1 · 日本語",systemImage:"waveform")
                    .font(.callout).foregroundStyle(.secondary)
            }
            #else
            JapaneseAssetsPanel()
            #endif
            Text("DJI Mic 3 の Bluetooth 直結では、本体ボタンからの録音開始・停止は未対応です。").font(.caption).foregroundStyle(.secondary)
            Button("マイクと日本語入力を試す…"){refresh();audioTest = true}
                .sheet(isPresented:$audioTest){
                    VoiceTrial(inputs:$inputs)
                }
            Text("複数選択中に「選んだファイルの差分を説明して」「これらのファイルの中身を比較して」と話すと、引用前に内容を確認できます。").font(.caption).foregroundStyle(.secondary)
            Text("トラックパッドでコードを選択し、右⌘を200ms以上押しながら話します。離して確定し、Enter で送信します。").font(.callout)
            DisclosureGroup("追加のショートカットと外部コントローラ") {
                VStack(alignment:.leading,spacing:10) {
                    Picker("録音キー",selection:$hold) {
                        Text("オフ").tag(0)
                        ForEach(HoldKey.keys.keys.sorted(),id:\.self){key in Text("F"+String(key)).tag(key)}
                    }
                    if HoldKey.keys[hold] != nil {
                        Picker("会話欄以外の録音方式",selection:$toggle) {
                            Text("長押し").tag(false)
                            Text("押すたびに切替").tag(true)
                        }.pickerStyle(.segmented)
                        Text("会話欄は常に長押しです。").font(.caption)
                        Text(toggle ? "録音キーを1回押すと録音開始、もう1回で停止します。" : "録音キーを離すと文字起こしを確定します。すぐに停止する場合は「押すたびに切替」を選んでください。")
                            .font(.caption).foregroundStyle(.secondary)
                        Button("F"+String(hold)+" の動作を試す（録音なし）"){testing = true}
                            .sheet(isPresented:$testing){RecordingKeyTest(key:hold,toggle:toggle)}
                    }
                    Button("TourBox の割り当てを試す…"){practice = true}
                        .sheet(isPresented:$practice){TourPractice(hold:hold,toggle:toggle)}
                    TourMappingGrid(rows:TourMapping.rows(hold,toggle))
                    Text("「ステージして」で差分を確認　⌃⇧⌘Return で追加　Esc で取り消し").font(.caption)
                    Text("Pi　一覧取得 ⌃⌘M　前後のモデル ⌃⌥⌘[ ]　会話の保存・再開 ⌃⌥⌘R　履歴の確認 ⌃⌥⌘H").font(.caption)
                    Text("コミット　録音キーで入力　C1（⌃⌘E）で反映　Tall ＋ C1（⌘Return）で確認　Esc で録音取消").font(.caption)
                    Text("宛先　⌥⌘1 メモ　⌥⌘2 Codex　⌥⌘3 Pi").font(.caption)
                    Text("送信確認と送信は別のキーに割り当ててください。固定した引用は送信後も残ります。").font(.callout)
                    Text("引用一覧を開いて ⌃⌥⌘E　移動 ⌥↑↓　全文 Return　固定切替 ⌥P").font(.caption)
                    Text("引用候補は「2番」のように話すか、⌥⌘↑↓ で選び、Return で追加します。").font(.caption)
                    Text("Knob ↑↓　分岐 ⌥⌘　ファイル ⇧⌥⌘　セッション ⌃⌘").font(.caption)
                    Text("変更確認　前後のファイル ⌃⇧⌘← →　左右比較 ⌃⇧⌘F　確認切替 ⌃⇧⌘E　今回だけ許可 ⌃⇧⌘Return　拒否 Esc").font(.caption)
                    Text("現在地を表示して ⌥⌘B　この分岐を折り畳んで ⇧⌥⌘B").font(.caption)
                    Text("親へ ⌥⌘←　分岐に進む ⌥⌘→　メインへ ⇧⌥⌘←").font(.caption)
                    Text("「合流元を開いて」で合流時の会話を選択。⌥⌘→ でその分岐へ移動します。").font(.caption)
                    Text("図解・Preview の修正コメント ⌃⌘Y　録音キーで入力　閉じる Esc").font(.caption)
                    Text("合流を確認 ⇧⌥⌘M　左右比較 ⇧⌥⌘F").font(.caption)
                    Text("TourBox Console の Takt 用プリセットへの割り当て例です。⌘K で入力欄を Takt 操作に切り替え、右⌘を押している間だけ話します。録音終了後は文字を確認してから保存・送信します。").font(.callout).foregroundStyle(.secondary)
                }.padding(.top,8)
            }
        }.fixedSize(horizontal:false,vertical:true)
    }
}

struct ReferenceChoice:Identifiable {
    let id = UUID()
    let scope:ReferenceScope
    let items:[ContextTray.Item]
    var options:[OperationRequest.Target] {
        items.indices.map { .init(id:String($0),label:items[$0].text,names:[],current:false) }
    }
    func selected(_ ids:Set<String>)->ContextTray.Item? {
        guard ids.count == 1,let id = ids.first,let index = Int(id),String(index) == id,
              items.indices.contains(index) else {return nil}
        return items[index]
    }

}

struct ReferencePicker:View {
    let choice:ReferenceChoice
    let apply:(ContextTray.Item)->Void
    var body:some View {
        SpokenTargetPicker(options:choice.options,referencePinned:choice.items.allSatisfy(\.pinned)) {ids in
            if let item = choice.selected(ids) {apply(item)}
        }
    }
}

struct RecordingKeyTest:View {
    let key:Int
    let toggle:Bool
    @Environment(\.dismiss) private var dismiss
    @LocalState private var started:ContinuousClock.Instant?
    @LocalState private var result = ""
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("F"+String(key)+" · "+(toggle ? "押すたびに切替":"長押し")).font(.headline)
            Text("マイクは使いません。設定した録音キーで試してください。")
            HStack {
                Circle().fill(started == nil ? Color.secondary:Color.accentColor).frame(width:10,height:10)
                Text(started == nil ? "入力待ち" : toggle ? "開始を検出 · もう一度押して停止":"押下を検出 · 離して停止")
            }
            if !result.isEmpty {Text(result).font(.callout).foregroundStyle(.secondary)}
            HStack {Spacer();Button("閉じる"){dismiss()}.keyboardShortcut(.cancelAction)}
        }.padding(22).frame(width:380).background {
            HoldInput(active:started != nil,ready:started == nil,start:{
                started = .now
                result = ""
            },finish:{
                guard let start = started else {return}
                let duration = start.duration(to:.now)
                started = nil
                let ms = duration.components.seconds*1000 + duration.components.attoseconds/1_000_000_000_000_000
                result = "停止を検出 · "+String(ms)+" ms"
                if !toggle && ms < 180 {result += "。長押ししたのにすぐ停止した場合は、押すたびに切り替える方式を試してください。"}
            },cancel:{
                started = nil
                result = "テストを中断しました。"
            })
        }
    }
}

struct VoiceTrial:View {
    @Binding var inputs:InputInventory
    @AppStorage(Microphone.preference) private var uid = ""
    @StateObject private var voice = Dictation()
    @Environment(\.dismiss) private var dismiss
    @AppStorage(HoldKey.preference) private var key = 0
    @AppStorage(HoldKey.togglePreference) private var toggle = false

    @LocalState private var status:LocalSpeechStatus?
    @LocalState private var speechCheck:Task<Void,Never>?
    @LocalState private var mic = AVCaptureDevice.authorizationStatus(for:.audio)
    @LocalState private var recognition = SFSpeechRecognizer.authorizationStatus()
    private func refresh() {
        guard !voice.busy else {return}
        speechCheck?.cancel()
        mic = AVCaptureDevice.authorizationStatus(for:.audio)
        if VoiceEngine.usesWhisper {
            status=nil
            return
        }
        status = voice.refreshSpeech()
        if status != .ready {
            speechCheck = Task {
                let installed = await JapaneseAssets.installedModule() != nil
                if !Task.isCancelled,installed {status = .ready}
            }
        }
        mic = AVCaptureDevice.authorizationStatus(for:.audio)
        recognition = SFSpeechRecognizer.authorizationStatus()
    }
    private var permissions:String {
        func label(_ granted:Bool,_ undecided:Bool,_ restricted:Bool)->String {
            granted ? "許可済み" : undecided ? "未確認" : restricted ? "制限あり":"未許可"
        }
        if VoiceEngine.usesWhisper {return "Whisper · マイク "+label(mic == .authorized,mic == .notDetermined,mic == .restricted)}
        return "マイク "+label(mic == .authorized,mic == .notDetermined,mic == .restricted)
            + "　音声認識 "+label(recognition == .authorized,recognition == .notDetermined,recognition == .restricted)
    }
    private var canStart:Bool {
        if VoiceEngine.usesWhisper {
            return inputs.input(uid) != nil && VoiceEngine.model != nil && mic != .denied && mic != .restricted
        }
        return inputs.input(uid) != nil && (status == .ready || recognition == .notDetermined)
            && mic != .denied && mic != .restricted && recognition != .denied && recognition != .restricted
    }
    private func stop() {
        if voice.recording {voice.finish()} else if !voice.finishing {voice.cancel()}
    }
    var body:some View {
        VoiceTrialPanel(device:inputs.label(uid),permissions:permissions,key:key,toggle:toggle,voice:voice,available:canStart,
                        deviceConnected:inputs.input(uid) != nil,status:status,
                        denied:mic == .denied || (!VoiceEngine.usesWhisper && recognition == .denied),refresh:refresh,
                        meterEnabled:mic != .denied && mic != .restricted,
                        start:{voice.requestStart()},stop:stop,close:{voice.cancel();dismiss()})
            .background {
                HoldInput(active:voice.busy && !voice.finishing,ready:!voice.busy && canStart,start:{voice.requestStart()},
                          finish:stop,cancel:{voice.cancel()})
            }
            .onAppear {refresh()}
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)){_ in refresh()}
            .onChange(of:voice.busy){_,active in if !active {refresh()}}
            .onDisappear {speechCheck?.cancel();voice.cancel()}
    }
}

struct VoiceTrialPanel:View {
    let device,permissions:String
    let key:Int
    let toggle:Bool
    @ObservedObject var voice:Dictation
    var available = true
    var deviceConnected = true
    var status:LocalSpeechStatus? = nil
    var denied = false
    var refresh:()->Void = {}
    var meterEnabled = true
    let start,stop,close:()->Void
    static func operation(_ result:DictationResult)->TaktIntent? {
        guard result.issue == nil else {return nil}
        return OperationRequest.parse(result.text,spoken:true).intent
    }
    var body:some View {
        let intent = voice.busy ? nil : Self.operation(voice.result)
        VStack(alignment:.leading,spacing:13) {
            Text("音声入力テスト").font(.title2.bold())
            Label(device,systemImage:"mic").lineLimit(2)
            HStack {
                Text(permissions).font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("再確認",action:refresh).disabled(voice.busy)
            }
            if denied {
                Text("システム設定の「プライバシーとセキュリティ」で未許可の項目を確認してください。").font(.callout)
            }
            if let status {
                Label(status.label,systemImage:status == .ready ? "checkmark.circle":"exclamationmark.triangle")
                    .font(.callout).foregroundStyle(status == .ready ? Color.secondary:Color.orange)
            }
            Text("この Mac で文字起こしします。操作の実行や外部への送信は行いません。閉じるとテスト内容を消去します。").font(.callout)
            Divider()
            Text("「12行目から18行目を図で説明して」と話してみてください。")
            if HoldKey.keys[key] != nil {
                Text("録音キー · F"+String(key)+(toggle ? " を押すたびに開始・停止":" を押している間だけ録音")).font(.callout).foregroundStyle(.secondary)
            }
            Pulse(accent:.accentColor,feedback:VoiceFeedback(recording:voice.recording,
                  classifying:intent != nil && intent != .unknown ? .confirmed:.off,
                  error:!voice.busy && !voice.status.isEmpty && !voice.finalized && (voice.measuredPeak ?? 0) == 0),volume:voice.volume)
            Text(voice.status.isEmpty ? (available ? "待機中":deviceConnected ? "録音できません。上の状態を確認してください。":"入力機器を接続するか、マイクを選び直してください。") : voice.status).font(.callout)
            if voice.levelOnly || voice.measuredPeak != nil {
                VStack(alignment:.leading,spacing:8) {
                    ProgressView(value:voice.levelOnly ? voice.volume : voice.measuredPeak ?? 0,total:1)
                    Text("最大レベル " + String(Int((voice.measuredPeak ?? 0)*100)) + "% · 保存、文字起こし、送信なし").font(.caption)
                }.frame(height:80)
            } else {
            ScrollView {
                Text(verbatim:voice.displayText.isEmpty ? "ここに認識した文章が表示されます。" : voice.displayText)
                    .textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
            }.padding(10).frame(height:80).background(.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:12))
            }
            if let intent {
                Text(intent == .unknown ? "定型操作に一致しませんでした。" : "操作候補 · "+intent.title)
                    .font(.callout).foregroundStyle(Color.accentColor)
            }
            HStack {
                Button("閉じる",action:close).keyboardShortcut(.cancelAction)
                Spacer()
                if !voice.busy {
                    Button("音量だけ試す",action:voice.requestLevelTest)
                        .disabled(!meterEnabled || !deviceConnected)
                        .help("10秒間の入力レベルを測定します。保存や文字起こしは行いません。")
                }
                Button(voice.recording ? (voice.levelOnly ? "測定停止":"録音停止") : "録音開始",action:voice.busy ? stop:start)
                    .keyboardShortcut("d",modifiers:[.shift,.command]).buttonStyle(.borderedProminent)
                    .disabled(!voice.recording && (voice.busy || !available))
            }
        }.padding(22).frame(width:430)
    }
}
