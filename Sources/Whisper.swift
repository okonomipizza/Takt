import Foundation
@preconcurrency import AVFoundation

enum VoiceEngine {
    static let preference = "voice.engine"
    static let whisper = "whisper.cpp"
    static let apple = "Apple Speech"
    static var usesWhisper:Bool {
        #if TAKT_WHISPER
        UserDefaults.standard.string(forKey:preference) != apple
        #else
        false
        #endif
    }
    static func prepare() async {
        #if TAKT_WHISPER
        guard usesWhisper,let model else {return}
        // A failed warm-up is retried at transcription, where errors can be shown.
        try? await WhisperWorker.shared.prepare(model:model)
        #endif
    }
    static let turboPreference = "voice.largeV3Turbo"
    static let turboURL = URL.applicationSupportDirectory.appendingPathComponent("Takt/Models/ggml-large-v3-turbo-q5_0.bin")
    static var turboInstalled:Bool {FileManager.default.isReadableFile(atPath:turboURL.path)}
    static var model:URL? {
        if UserDefaults.standard.bool(forKey:turboPreference),turboInstalled {return turboURL}
        return Bundle.main.url(forResource:"ggml-small",withExtension:"bin")
    }
}

#if TAKT_WHISPER
import Metal
import CryptoKit

// No destination exists between presses. Check timestamps before copying PCM,
// since the first callback can contain samples from before the key went down.
final class PressGate:@unchecked Sendable {
    private let lock = NSLock()
    private var first:(@Sendable ()->Void)?
    func onFirst(_ callback:@escaping @Sendable ()->Void) {lock.withLock {first=callback}}
    private var route:(UUID,UInt64,@Sendable (AVAudioPCMBuffer)->Void)?
    func arm(_ id:UUID,at time:UInt64,receive:@escaping @Sendable (AVAudioPCMBuffer)->Void)->Bool {
        lock.withLock {
            guard route == nil else {return false}
            route = (id,time,receive)
            return true
        }
    }
    func close(_ id:UUID? = nil) {
        lock.withLock {if id == nil || route?.0 == id {route=nil}}
    }
    func push(_ time:AVAudioTime,_ buffer:()->AVAudioPCMBuffer) {
        lock.withLock {
            if let first {self.first=nil;first()}
            guard let route,time.isHostTimeValid,time.hostTime >= route.1 else {return}
            route.2(buffer())
        }
    }
}


// Only the atomic cancellation flag crosses the serial decoder boundary.
private final class WhisperCancellation:@unchecked Sendable {
    let pointer:UnsafeMutableRawPointer
    init()throws {
        guard let p=takt_cancel_new() else {throw Failure("音声認識を準備できません。")}
        pointer=p
    }
    func cancel(){takt_cancel_set(pointer)}
    deinit {takt_cancel_free(pointer)}
}
private final class WhisperContext {
    let pointer:UnsafeMutableRawPointer
    init(model:URL)throws {
        if model == VoiceEngine.turboURL {
            let bytes = try Data(contentsOf:model,options:.mappedIfSafe)
            let digest = SHA256.hash(data:bytes).map {String(format:"%02x",$0)}.joined()
            guard digest == "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2"
            else {throw Failure("Large v3 Turbo のファイルを確認できません。設定の音声で Small を選択してください。")}
        }
        let gpu = MTLCreateSystemDefaultDevice() != nil
        guard let p=takt_whisper_open(model.path,gpu) ?? (gpu ? takt_whisper_open(model.path,false):nil)
        else {throw Failure("Whisper モデルを読み込めません。アプリを再インストールしてください。")}
        pointer=p
    }
    deinit {takt_whisper_close(pointer)}
}
private actor WhisperWorker {
    static let shared=WhisperWorker()
    private var context:WhisperContext?
    private var loaded:URL?
    func prepare(model:URL)throws {
        try Task.checkCancellation()
        if loaded != model {
            context=nil
            loaded=nil
            context=try WhisperContext(model:model)
            loaded=model
        }
    }
    func decode(_ samples:[Float],model:URL,token:WhisperCancellation)throws -> String {
        try prepare(model:model)
        try Task.checkCancellation()
        guard let context else {throw Failure("Whisper の初期化に失敗しました。")}
        let text = samples.withUnsafeBufferPointer { buffer in
            takt_whisper_run(context.pointer,buffer.baseAddress,Int32(buffer.count),token.pointer)
                .map {String(cString:$0)}
        }
        try Task.checkCancellation()
        guard let text else {throw Failure("Whisper の文字起こしに失敗しました。")}
        return text.trimmingCharacters(in:.whitespacesAndNewlines)
    }
}

// Tap and stop may race. Close the buffer once and transfer its storage to the worker.
final class WhisperCapture:@unchecked Sendable {
    private let lock=NSLock()
    private let frames:SpeechFrames
    private var samples:[Float]?=[]
    private var failed=false
    private var reason = "Whisper が発話を判別できませんでした。"
    var emptyReason:String {lock.withLock {reason}}
    static func rejection(_ audio:ArraySlice<Float>)->String? {
        let ms = audio.count/16
        if audio.isEmpty {return "マイクから音声が届く前に終了しました。右⌘を押し、波形に色がついてから話してください。"}
        if ms < 200 {return "入力が短すぎます（\(ms) ms）。波形に色がついてから話してください。"}
        if !audio.contains(where:{abs($0)>0.0001}) {return "マイクから無音が届いています。ミュートと入力先を確認してください。"}
        if !hasSpeech(audio) {return "声と雑音を区別できませんでした（\(ms) ms）。マイクの位置と入力音量を確認してください。"}
        return nil
    }
    // Reuse only a full prefix when nothing but quiet frames followed it.
    private var decoded:(end:Int,text:String)?
    private static func levels(_ samples:ArraySlice<Float>)->[Float] {
        // 20 ms frame energy after removing DC. One isolated peak is not speech.
        stride(from:samples.startIndex,to:samples.endIndex-319,by:320).map { start in
            var sum:Float=0, energy:Float=0
            for x in samples[start..<(start+320)] {sum += x; energy += x*x}
            return sqrt(max(0,energy/320 - (sum/320)*(sum/320)))
        }
    }
    static func hasSpeech(_ samples:ArraySlice<Float>)->Bool {
        let rms = levels(samples)
        guard rms.count >= 10 else {return false}
        let floor = rms.sorted()[rms.count/10]
        let threshold = max(0.0007, min(floor*1.8, max(0.004,floor*1.3)))
        return rms.lazy.filter {$0 > threshold}.prefix(5).count == 5
    }
    init(format:AVAudioFormat)throws {
        guard let mono=AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:16000,channels:1,interleaved:false)
        else {throw Failure("音声形式を準備できません。")}
        frames=try SpeechFrames(from:format,to:mono)
        samples?.reserveCapacity(16000*121)
    }
    func append(_ buffer:AVAudioPCMBuffer) {
        lock.withLock {
            guard !failed,let count=samples?.count else {return}
            guard let chunk=try? frames.convert(buffer),let data=chunk.floatChannelData,
                  count+Int(chunk.frameLength)<=16000*122 else {failed=true;return}
            samples?.append(contentsOf:UnsafeBufferPointer(start:data[0],count:Int(chunk.frameLength)))
        }
    }
    // A single consumer decodes the latest window. Never queue old windows
    // behind a slow inference, and never consume the audio used for the final pass.
    func preview(model:URL,after:Int) async throws -> (count:Int,text:String)? {
        let snapshot:([Float],Int)? = lock.withLock {
            guard !failed,let samples,samples.count-after>=6400 else {return nil}
            // Keep the preview window anchored until the entire block has been decoded.
            let block = 12*16000
            let start = (after/block)*block
            let end = min(samples.count,start+block)
            return (Array(samples[start..<end]),end)
        }
        guard let (window,count)=snapshot else {return nil}
        try Task.checkCancellation()
        let fresh=window.suffix(count-after)
        guard Self.levels(fresh).contains(where:{$0 > 0.0007}) else {return (count,"")}
        let result=try await recognize(window,model:model)
        if count == window.count && !result.isEmpty {
            lock.withLock {decoded=(count,result)}
        }
        return (count,result)
    }
    func transcribe(model:URL) async throws -> String {
        let audio=try lock.withLock { () throws -> [Float] in
            defer {samples=nil}
            guard !failed,let samples else {throw Failure("録音データを変換できませんでした。")}
            return samples
        }
        if let problem=Self.rejection(audio[...]) {
            lock.withLock {reason=problem}
            return ""
        }
        if let cached=lock.withLock({decoded}),cached.end<=audio.count,
           !audio[cached.end...].contains(where:{abs($0)>0.0005}) {
            return cached.text
        }
        return try await recognize(audio,model:model)
    }
    private func recognize(_ audio:[Float],model:URL) async throws -> String {
        guard audio.count>=3200,Self.hasSpeech(audio[...]) else {return ""}
        let peak = audio.reduce(Float(0)){max($0,abs($1))}
        let gain = min(24,0.25/max(peak,0.0001))
        let input = gain > 1 ? audio.map{$0*gain}:audio
        let token=try WhisperCancellation()
        return try await withTaskCancellationHandler {
            try await WhisperWorker.shared.decode(input,model:model,token:token)
        } onCancel: {token.cancel()}
    }
}
#endif
