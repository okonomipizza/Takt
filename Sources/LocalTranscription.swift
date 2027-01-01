@preconcurrency import Speech
@preconcurrency import AVFoundation
import Foundation

// One converter per tap. Only the serial audio callback mutates it.
final class SpeechFrames: @unchecked Sendable {
    private let converter:AVAudioConverter
    private var pending:AVAudioPCMBuffer?
    init(from:AVAudioFormat,to:AVAudioFormat) throws {
        guard from.sampleRate > 0,to.sampleRate > 0,let converter = AVAudioConverter(from:from,to:to) else {
            throw Failure("マイクの音声形式を変換できません。")
        }
        self.converter = converter
        converter.primeMethod = .none
        if from.channelCount > 1 && to.channelCount == 1 {converter.downmix = true}
    }
    static func level(_ input:AVAudioPCMBuffer) -> Double {
        guard let channels = input.floatChannelData else {return 0}
        var peak:Float = 0
        for channel in 0..<Int(input.format.channelCount) {
            let samples = channels[channel]
            for frame in 0..<Int(input.frameLength) {
                peak = max(peak,abs(samples[frame * input.stride]))
            }
        }
        return min(1,Double(peak)*5)
    }
    func convert(_ input:AVAudioPCMBuffer)throws -> AVAudioPCMBuffer {
        let output = converter.outputFormat
        let count = ceil(Double(input.frameLength)*output.sampleRate/converter.inputFormat.sampleRate)+64
        guard input.format == converter.inputFormat,count < Double(UInt32.max),
              let result = AVAudioPCMBuffer(pcmFormat:output,frameCapacity:UInt32(count)) else {
            throw Failure("録音中にマイクの音声形式が変わりました。")
        }
        pending = input
        defer {pending = nil}
        var error:NSError?
        let status = converter.convert(to:result,error:&error) { [self] _,state in
            guard let buffer = pending else {state.pointee = .noDataNow;return nil}
            pending = nil
            state.pointee = .haveData
            return buffer
        }
        guard status != .error,error == nil,pending == nil else {throw Failure("音声の変換に失敗しました。")}
        return result
    }
}

struct SpeechSegments {
    private(set) var confirmed = ""
    private(set) var pending = ""
    mutating func update(_ text:String,final:Bool)->String {
        pending = final ? "" : text
        if final {confirmed += text}
        return confirmed+pending
    }
    var finalText:String? {pending.isEmpty && !confirmed.isEmpty ? confirmed:nil}
}

enum JapaneseModule:Sendable {
    case speech(SpeechTranscriber)
    case dictation(DictationTranscriber)
    var analyzerModule:any SpeechModule {
        switch self {
        case .speech(let module):module
        case .dictation(let module):module
        }
    }
}

final class LocalTranscription:Sendable {
    private let module:JapaneseModule
    private let analyzer:SpeechAnalyzer
    private let frames:SpeechFrames
    private let stream = AsyncThrowingStream<AnalyzerInput,Error>.makeStream(bufferingPolicy:.bufferingOldest(96))

    init(module:JapaneseModule,format:AVAudioFormat) async throws {
        guard let target = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:[module.analyzerModule],considering:format) else {
            throw Failure("日本語の音声入力形式を取得できません。")
        }
        frames = try SpeechFrames(from:format,to:target)
        self.module = module
        analyzer = SpeechAnalyzer(modules:[module.analyzerModule])
    }
    func append(_ input:AVAudioPCMBuffer) {
        do {
            let buffer = try frames.convert(input)
            guard buffer.frameLength > 0 else {return}
            if case .dropped = stream.continuation.yield(AnalyzerInput(buffer:buffer)) {
                throw Failure("音声処理が追いつきませんでした。短く区切ってください。")
            }
        } catch {stream.continuation.finish(throwing:error)}
    }
    func end() {stream.continuation.finish()}
    func cancel() {
        end()
        Task {await analyzer.cancelAndFinishNow()}
    }
    private func process() async throws {
        do {
            _ = try await analyzer.analyzeSequence(stream.stream)
            try await analyzer.finalizeAndFinishThroughEndOfInput()
        } catch {
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }
    func run(update:@MainActor @Sendable (String)->Void) async throws -> String {
        async let feed:Void = process()
        var segments = SpeechSegments()
        do {
            switch module {
            case .speech(let speech):
                for try await result in speech.results {
                    try Task.checkCancellation()
                    await update(segments.update(String(result.text.characters),final:result.isFinal))
                }
            case .dictation(let dictation):
                for try await result in dictation.results {
                    try Task.checkCancellation()
                    await update(segments.update(String(result.text.characters),final:result.isFinal))
                }
            }
            try await feed
            try Task.checkCancellation()
            guard let text = segments.finalText else {throw Failure("音声の確定結果を取得できませんでした。")}
            return text
        } catch {
            cancel()
            throw error
        }
    }
}
