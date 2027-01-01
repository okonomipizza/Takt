import SwiftUI
import Combine
@preconcurrency import Speech
@preconcurrency import AVFoundation

// Configure off the UI thread. Ownership transfers once to Dictation before
// installing the tap. A cancelled request never starts the engine.
private final class PreparedInput:@unchecked Sendable {
    let engine:AVAudioEngine
    let device:Microphone
    private init(uid:String)throws {
        let engine = AVAudioEngine()
        let devices = try Microphone.available()
        let selected = try Microphone.resolve(uid,devices:devices)
            ?? Microphone.systemInput(Microphone.defaultID(),devices:devices)
        try Task.checkCancellation()
        let node = engine.inputNode
        try Task.checkCancellation()
        if #available(macOS 27, *) {
            try node.withAUAudioUnit {unit in
                if unit.deviceID != selected.device {try unit.setDeviceID(selected.device)}
            }
        } else {
            let unit = node.auAudioUnit
            if unit.deviceID != selected.device {try unit.setDeviceID(selected.device)}
        }
        self.engine = engine
        self.device = selected
    }
    static func open(uid:String) async throws -> PreparedInput {
        try await withThrowingTaskGroup(of:PreparedInput.self) { group in
            group.addTask {try PreparedInput(uid:uid)}
            return try await group.next()!
        }
    }
}

private final class AudioSink: @unchecked Sendable {
    #if TAKT_WHISPER
    var whisper:WhisperCapture?
    #endif
    var local:LocalTranscription?
    let request:SFSpeechAudioBufferRecognitionRequest?
    init(levelOnly:Bool) {request = levelOnly ? nil:SFSpeechAudioBufferRecognitionRequest()}
    func install(_ node: AVAudioInputNode, format:AVAudioFormat, level: @escaping @Sendable (Double) -> Void) throws {
        if #available(macOS 27, *) {
            try node.installAudioTap(onBus:0,bufferSize:1024,format:format) { [self] source,_ in
                consume(AVAudioPCMBuffer(copying:source),level:level)
            }
        } else {
            node.installTap(onBus:0,bufferSize:1024,format:format) { [self] buffer,_ in
                consume(buffer,level:level)
            }
        }
    }
    fileprivate func consume(_ buffer:AVAudioPCMBuffer,level:@Sendable (Double)->Void) {
        #if TAKT_WHISPER
        whisper?.append(buffer)
        #endif
        if let local {local.append(buffer)} else {request?.append(buffer)}
        level(SpeechFrames.level(buffer))
    }
}

#if TAKT_WHISPER
@MainActor final class WarmMic:ObservableObject {
    @Published private(set) var ready = false
    static let shared = WarmMic()
    static let preference = "takt.keepMicOpen"
    static var enabled:Bool {VoiceEngine.usesWhisper && UserDefaults.standard.bool(forKey:preference)}
    private var gate = PressGate()
    private var input:PreparedInput?
    private var uid = ""
    private var generation = UUID()
    private var opening:Task<PreparedInput,Error>?
    func disconnect() {
        ready=false
        generation = UUID()
        opening?.cancel()
        opening=nil
        gate.close()
        gate=PressGate()
        if let input {
            input.engine.stop()
            input.engine.inputNode.removeTap(onBus:0)
        }
        input=nil
    }
    func maintain() async {
        guard Self.enabled else {return}
        guard await AVCaptureDevice.requestAccess(for:.audio) else {return}
        while !Task.isCancelled && Self.enabled {
            let key = UserDefaults.standard.string(forKey:Microphone.preference) ?? ""
            do {
                if let input {
                    let devices = try Microphone.available()
                    guard input.engine.isRunning,key == uid else {throw Failure("入力機器が変わりました。")}
                    try input.device.verify(key.isEmpty ? Microphone.defaultID():input.device.device,devices:devices)
                } else {_ = try await connect(key)}
            } catch {if !Task.isCancelled {disconnect()}}
            do {try await Task.sleep(for:.seconds(2))} catch {return}
        }
    }
    fileprivate func connect(_ key:String) async throws -> PreparedInput {
        try Task.checkCancellation()
        if uid != key {disconnect();uid=key}
        if let input,input.engine.isRunning {return input}
        if input != nil {disconnect()}
        let id = generation
        let task = opening ?? Task {try await PreparedInput.open(uid:key)}
        opening=task
        defer {if id == generation {opening=nil}}
        let candidate = try await task.value
        try Task.checkCancellation()
        guard id == generation,Self.enabled,key == (UserDefaults.standard.string(forKey:Microphone.preference) ?? "")
            else {throw CancellationError()}
        if let input {return input}
        let node = candidate.engine.inputNode
        let format = node.inputFormat(forBus:0)
        guard format.channelCount > 0,format.sampleRate > 0 else {throw Failure("入力形式を確認してください。")}
        let gate = self.gate
        gate.onFirst { [weak self] in
            Task { @MainActor in
                guard let self,self.generation==id,self.input != nil else {return}
                self.ready=true
            }
        }
        if #available(macOS 27,*) {
            try node.installAudioTap(onBus:0,bufferSize:512,format:format){source,time in
                gate.push(time){AVAudioPCMBuffer(copying:source)}
            }
        } else {
            node.installTap(onBus:0,bufferSize:512,format:format){buffer,time in
                gate.push(time){buffer}
            }
        }
        do {try candidate.engine.start()} catch {node.removeTap(onBus:0);throw error}
        input=candidate
        return candidate
    }
    fileprivate func arm(_ id:UUID,key:String,level:@escaping @Sendable (Double)->Void)throws -> AudioSink? {
        guard Self.enabled,key == uid,let input,input.engine.isRunning else {return nil}
        let start = mach_absolute_time()
        let stream = AudioSink(levelOnly:true)
        stream.whisper = try WhisperCapture(format:input.engine.inputNode.inputFormat(forBus:0))
        guard gate.arm(id,at:start,receive:{buffer in stream.consume(buffer,level:level)})
            else {throw Failure("別の音声入力を使用中です。")}
        return stream
    }
    var currentEngine:AVAudioEngine? {input?.engine}
    func close(_ id:UUID) {gate.close(id)}
    func current(_ engine:AVAudioEngine)->Bool {input?.engine === engine && engine.isRunning}
}
#endif

struct DictationResult {
    let text:String
    let issue:String?
    init(text:String,finalized:Bool,status:String) {
        self.text = text
        let empty = text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        if finalized && !empty {issue = nil}
        else if finalized || status.isEmpty {issue = "音声を認識できませんでした。"}
        else {issue = status}
    }
}

@MainActor final class Dictation: ObservableObject {
    @Published var busy = false
    @Published var recording = false
    @Published private(set) var inputReady = false
    private(set) var finishing = false
    @Published var transcript = ""
    @Published private(set) var previewText = ""
    var displayText:String {previewText.isEmpty ? transcript:previewText}
    private var previewTask:Task<Void,Never>?
    @Published private(set) var finalized = false
    @Published var status = ""
    @Published var volume = 0.0
    private var token = UUID()
    private var engine = AVAudioEngine()
    private var warmID:UUID?
    private var provisional:AudioSink?
    private var primedEngine:AVAudioEngine?
    func prime() {
        #if TAKT_WHISPER
        guard !busy,foreground,WarmMic.enabled,warmID == nil else {return}
        try? armWarm()
        #endif
    }
    #if TAKT_WHISPER
    private func armWarm() throws {
        let id=UUID()
        guard let stream = try WarmMic.shared.arm(id,key:inputID,level:{ [weak self] peak in
            Task { @MainActor in
                guard let self,self.warmID==id,self.recording else {return}
                self.updateVolume(peak)
            }
        }) else {throw Failure("マイクを準備しています。もう一度お試しください。")}
        primedEngine=WarmMic.shared.currentEngine
        provisional=stream
        warmID=id
    }
    #endif
    func discardPress() {
        #if TAKT_WHISPER
        if let warmID {WarmMic.shared.close(warmID)}
        #endif
        warmID=nil
        primedEngine=nil
        provisional=nil
    }
    private var startup:Task<Void,Never>?
    private var monitor:Task<Void,Never>?
    private var activeInput:Microphone?
    private var followsSystem = false
    private var inactivity:AnyCancellable?
    private var deadline:Task<Void,Never>?
    private var pending:Task<Void,Never>?

    init(notifications:NotificationCenter = .default) {
        inactivity = notifications.publisher(for:NSApplication.willResignActiveNotification)
            .sink { [weak self] _ in
                // AppKit delivers application lifecycle notifications on the main thread.
                MainActor.assumeIsolated {self?.interruptCapture()}
            }
    }
    private func interruptCapture() {
        pending?.cancel()
        pending = nil
        if !busy {discardPress()}
        guard busy,!finishing else {return}
        transcript = ""
        complete("アプリを離れたため、音声入力を取り消しました。")
    }
    @Published private(set) var levelOnly = false
    @Published private(set) var measuredPeak:Double?
    func requestStart() {enqueue(levelOnly:false)}
    func requestLevelTest() {enqueue(levelOnly:true)}
    private func enqueue(levelOnly:Bool) {
        guard !busy else {return}
        pending?.cancel()
        pending = Task { @MainActor [weak self] in
            guard !Task.isCancelled else {return}
            await self?.start(levelOnly:levelOnly)
        }
    }
    private func verifyInput() -> Bool {
        #if TAKT_WHISPER
        if warmID != nil && !WarmMic.shared.current(engine) {
            complete("マイクの接続が変わりました。もう一度話してください。")
            return false
        }
        #endif
        guard let activeInput else {return true}
        do {try checkDevice(activeInput);return true}
        catch {
            transcript = ""
            complete(error.localizedDescription)
            return false
        }
    }
    private func checkDevice(_ selected:Microphone) throws {
        let actual:AudioDeviceID
        if #available(macOS 27, *) {
            actual = engine.inputNode.withAUAudioUnit { $0.deviceID }
        } else {
            actual = engine.inputNode.auAudioUnit.deviceID
        }
        let devices = try Microphone.available()
        try selected.verify(actual,devices:devices)
        if followsSystem {try selected.verify(Microphone.defaultID(),devices:devices)}
    }
    private var recognition:SFSpeechRecognitionTask?
    private var sink:AudioSink?
    private var pipeline:LocalTranscription?
    private var analysis:Task<Void,Never>?
    private var speech:SFSpeechRecognizer?
    func refreshSpeech() -> LocalSpeechStatus {
        if !busy {speech = SFSpeechRecognizer(locale:Locale(identifier:"ja-JP"))}
        return LocalSpeechStatus(speech)
    }

    #if RENDER_TEST
    var testAccess:((Bool) async -> Bool)?
    var testLimit:Duration?
    var testInput:String?
    #endif
    private var inputID:String {
        #if RENDER_TEST
        if let testInput {return testInput}
        #endif
        return UserDefaults.standard.string(forKey:Microphone.preference) ?? ""
    }
    private var foreground:Bool {
        #if RENDER_TEST
        if testAccess != nil {return true}
        #endif
        return NSApp.isActive
    }
    private func requestSpeech() async ->Bool {
        #if RENDER_TEST
        if let testAccess {return await testAccess(false)}
        #endif
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { @Sendable status in
                continuation.resume(returning:status == .authorized)
            }
        }
    }
    private func requestMicrophone() async ->Bool {
        #if RENDER_TEST
        if let testAccess {return await testAccess(true)}
        #endif
        if AVCaptureDevice.authorizationStatus(for:.audio) == .authorized {return true}
        return await AVCaptureDevice.requestAccess(for:.audio)
    }
    private var available:Bool {
        #if RENDER_TEST
        if testAccess != nil {return true}
        #endif
        return speech?.supportsOnDeviceRecognition == true && speech?.isAvailable == true
    }
    private func canContinue(_ id:UUID)->Bool {
        guard token == id,busy,!finishing else {return false}
        guard !Task.isCancelled,foreground else {interruptCapture();return false}
        return true
    }
    func start(levelOnly:Bool = false) async {
        guard !busy,!Task.isCancelled else {return}
        transcript = ""
        guard foreground else {complete("Takt を前面にしてから音声入力を開始してください。");return}
        self.levelOnly = levelOnly
        measuredPeak = nil
        finalized = false
        busy = true
        status = "入力を準備中…"
        let id = token
        let uid = inputID
        let module:JapaneseModule?
        let useWhisper = !levelOnly && VoiceEngine.usesWhisper
        if useWhisper && VoiceEngine.model == nil {complete("Whisper モデルがありません。アプリを再インストールしてください。");return}
        if levelOnly || useWhisper {module = nil} else {
            speech = SFSpeechRecognizer(locale:Locale(identifier:"ja-JP"))
            let authorized = await requestSpeech()
            guard canContinue(id) else {return}
            guard authorized else {complete("音声認識の許可が必要です。");return}
            module = available ? nil : await JapaneseAssets.installedModule()
            guard canContinue(id) else {return}
            guard module != nil || available else {complete(LocalSpeechStatus(speech).label);return}
        }
        let granted = await requestMicrophone()
        guard canContinue(id) else {return}
        guard granted else {complete("マイクの許可が必要です。");return}
        guard levelOnly || useWhisper || module != nil || available else {complete(LocalSpeechStatus(speech).label);return}
        guard uid == inputID else {
            complete("入力マイクの設定が変わりました。もう一度録音してください。")
            return
        }
        #if RENDER_TEST
        if testAccess != nil {
            if let testLimit {beginRecording(id,limit:testLimit)} else {beginRecording(id)}
            return
        }
        #endif
        startup = Task { [weak self] in
            do {try await Task.sleep(for:.seconds(8))} catch {return}
            guard let self,self.token == id,self.busy,!self.inputReady,!self.finishing else {return}
            self.complete("8秒間マイクの音声データが届きませんでした。入力先とBluetooth接続を確認してください。")
        }
        followsSystem = uid.isEmpty
        let selected:Microphone
        let stream:AudioSink
        let node:AVAudioInputNode
        let format:AVAudioFormat
        do {
            let input:PreparedInput
            #if TAKT_WHISPER
            if useWhisper && WarmMic.enabled {
                input = try await WarmMic.shared.connect(uid)
            } else {
                discardPress()
                input = try await PreparedInput.open(uid:uid)
            }
            #else
            input = try await PreparedInput.open(uid:uid)
            #endif
            guard canContinue(id) else {return}
            guard uid == inputID else {throw Failure("入力マイクの設定が変わりました。")}
            engine = input.engine
            node = engine.inputNode
            selected = input.device
            try checkDevice(selected)
            format = node.inputFormat(forBus:0)
            guard format.channelCount > 0 && format.sampleRate > 0 else {
                throw Failure("入力デバイスを確認してください。")
            }
            #if TAKT_WHISPER
            if useWhisper && WarmMic.shared.current(engine) {
                if provisional != nil && primedEngine !== engine {throw Failure("入力機器が変わりました。もう一度話してください。")}
                if provisional == nil {try armWarm()}
                guard let prepared=provisional else {throw Failure("マイクの準備に失敗しました。")}
                stream=prepared
                provisional=nil
            } else {
                stream=AudioSink(levelOnly:levelOnly || useWhisper)
                if useWhisper {stream.whisper=try WhisperCapture(format:format)}
            }
            #else
            stream=AudioSink(levelOnly:levelOnly)
            #endif
        } catch {if token == id {complete(error.localizedDescription)};return}
        if let module {
            do {
                let local = try await LocalTranscription(module:module,format:format)
                guard canContinue(id) else {local.cancel();return}
                guard uid == inputID else {local.cancel();complete("入力マイクの設定が変わりました。");return}
                try checkDevice(selected)
                stream.local = local
                pipeline = local
            } catch {if token == id {complete(error.localizedDescription)};return}
        }
        sink = stream
        stream.request?.requiresOnDeviceRecognition = true
        stream.request?.shouldReportPartialResults = true
        if warmID == nil {
            do { try stream.install(node,format:format) { [weak self] peak in
                Task { @MainActor in if let self,self.token == id,self.recording {self.updateVolume(peak)} }
            }
            } catch {sink=nil;complete(error.localizedDescription);return}
            do { try engine.start() } catch {complete(error.localizedDescription);return}
        }
        do {try checkDevice(selected)} catch {complete(error.localizedDescription);return}
        activeInput = selected
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                do {try await Task.sleep(for:.milliseconds(350))} catch {return}
                guard let self,self.token == id,self.recording else {return}
                guard self.verifyInput() else {return}
            }
        }
        if levelOnly {beginRecording(id,limit:.seconds(10));return}
        beginRecording(id)
        status = "録音中 · "+selected.name
        #if TAKT_WHISPER
        if let capture=stream.whisper,let model=VoiceEngine.model {
            previewTask=Task { [weak self] in
                var cursor=0
                var prefix=""
                while !Task.isCancelled {
                    do {
                        try await Task.sleep(for:.milliseconds(60))
                        guard let part=try await capture.preview(model:model,after:cursor) else {continue}
                        guard let self,self.token==id,self.recording,!Task.isCancelled else {return}
                        cursor=part.count
                        if !part.text.isEmpty {self.previewText=prefix+part.text}
                        if cursor.isMultiple(of:12*16000) {prefix=self.previewText}
                    } catch {return} // Final recognition remains available.
                }
            }
            return
        }
        #endif
        if let pipeline {
            analysis = Task { [weak self] in
                do {
                    let text = try await pipeline.run { [weak self] value in
                        guard let self,self.token == id else {return}
                        self.transcript = value
                    }
                    guard let self,self.token == id else {return}
                    guard self.finishing else {self.complete("録音終了前に音声認識が終了しました。");return}
                    self.transcript = text
                    self.complete("文字起こしを確認してください。",final:true)
                } catch {
                    guard let self,self.token == id else {return}
                    self.complete(error.localizedDescription)
                }
            }
            return
        }
        guard let speech,let request = stream.request else {complete("音声認識が利用できません。");return}
        recognition = speech.recognitionTask(with:request) { @Sendable [weak self] result,error in
            let text = result?.bestTranscription.formattedString
            let done = result?.isFinal == true
            let problem = error?.localizedDescription
            Task { @MainActor in
                guard let self, self.token == id else {return}
                guard self.verifyInput() else {return}
                if let text { self.transcript = text }
                if done || problem != nil {
                    self.complete(problem ?? "文字起こしを確認してください。",final:done && problem == nil)
                }
            }
        }
    }
    func updateVolume(_ peak:Double) {
        if !inputReady {startup?.cancel();startup=nil;inputReady = true}
        volume = peak
        if levelOnly {measuredPeak = max(measuredPeak ?? 0,peak)}
    }
    private func beginRecording(_ id:UUID,limit:Duration = .seconds(120)) {
        if levelOnly {status = "入力レベルを測定中 · 10秒で自動停止"}
        recording = true
        deadline = Task { [weak self] in
            do {try await Task.sleep(for:limit)} catch {return}
            guard let self,self.token == id,self.recording else {return}
            self.finish()
        }
    }
    private func releaseInput() {
        startup?.cancel()
        startup=nil
        previewTask?.cancel()
        previewTask=nil
        deadline?.cancel()
        deadline = nil
        activeInput = nil
        monitor?.cancel()
        monitor = nil
        let warm = warmID != nil
        discardPress()
        if warm {sink=nil;engine=AVAudioEngine()}
        if let sink {
            engine.stop()
            engine.inputNode.removeTap(onBus:0)
            if let local = sink.local {local.end()} else {sink.request?.endAudio()}
            self.sink = nil
        }
        volume = 0
        inputReady = false
        recording = false
    }
    func finish() {
        guard busy,recording,!finishing else {return}
        #if TAKT_WHISPER
        if let warmID {WarmMic.shared.close(warmID)}
        #endif
        guard verifyInput() else {return}
        if levelOnly {
            let peak = measuredPeak ?? 0
            complete(peak > 0 ? "入力信号を検出しました。" : "入力信号を確認できませんでした。",meter:peak)
            return
        }
        finishing = true
        #if TAKT_WHISPER
        let capture=sink?.whisper
        #endif
        releaseInput()
        status = "文字起こし中…"
        let id = token
        #if TAKT_WHISPER
        if let capture {
            guard let model=VoiceEngine.model else {complete("Whisper モデルを確認できません。");return}
            status="Whisper で文字起こし中…"
            analysis=Task { [weak self] in
                do {
                    let text=try await capture.transcribe(model:model)
                    guard let self,self.token==id,!Task.isCancelled else {return}
                    guard !text.isEmpty else {self.complete(capture.emptyReason);return}
                    self.transcript=text
                    self.complete("文字起こしを確認してください。",final:true)
                } catch {
                    guard let self,self.token==id,!Task.isCancelled else {return}
                    self.complete(error.localizedDescription)
                }
            }
            return
        }
        #endif
        Task {
            try? await Task.sleep(for:.seconds(5))
            if token == id {complete("確定を待てなかったため、途中の文章を確認してください。")}
        }
    }
    var result:DictationResult {DictationResult(text:transcript,finalized:finalized,status:status)}
    func cancel() {
        pending?.cancel()
        pending = nil
        transcript = ""
        complete("")
    }
    func complete(_ message:String,final:Bool = false,meter:Double? = nil) {
        finishing = false
        token = UUID()
        releaseInput()
        analysis?.cancel()
        analysis = nil
        if !final {pipeline?.cancel()}
        pipeline = nil
        recognition?.cancel()
        recognition = nil
        // VoiceBar reads the result synchronously when $busy publishes false.
        previewText = ""
        finalized = final
        status = message
        levelOnly = false
        measuredPeak = meter
        busy = false
    }
}

enum LocalSpeechStatus:Equatable {
    case missing, unsupported, unavailable, ready
    init(_ recognizer:SFSpeechRecognizer?) {
        self.init(recognizerExists:recognizer != nil,onDevice:recognizer?.supportsOnDeviceRecognition == true,
                  available:recognizer?.isAvailable == true)
    }
    init(recognizerExists:Bool,onDevice:Bool,available:Bool) {
        if !recognizerExists {self = .missing}
        else if !onDevice {self = .unsupported}
        else if !available {self = .unavailable}
        else {self = .ready}
    }
    var label:String {
        switch self {
        case .missing:"日本語の音声認識を初期化できません。"
        case .unsupported:"日本語のオンデバイス認識が利用できません。Takt の音声設定で認識データを確認してください。"
        case .unavailable:"日本語の音声認識サービスが現在利用できません。時間をおいて再確認してください。"
        case .ready:"日本語のオンデバイス認識に対応"
        }
    }
}
