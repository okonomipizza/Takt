import os
import Foundation
import AVFoundation
struct Failure:Error {let text:String;init(_ text:String){self.text=text}}
@main struct WhisperTest {
    static func main() async throws {
        let model=URL(fileURLWithPath:CommandLine.arguments[1])
        let mono=AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:16000,channels:1,interleaved:false)!
        let quiet=AVAudioPCMBuffer(pcmFormat:mono,frameCapacity:16000)!
        quiet.frameLength=16000
        quiet.floatChannelData![0].initialize(repeating:0,count:16000)
        let gate=PressGate()
        let first=UUID(),second=UUID()
        let before=AVAudioTime(hostTime:99),inside=AVAudioTime(hostTime:100)
        gate.push(before){fatalError("idle PCM copied")}
        let seen=OSAllocatedUnfairLock(initialState:[Int]())
        precondition(gate.arm(first,at:100){_ in seen.withLock{$0.append(1)}})
        gate.push(before){fatalError("pre-press PCM copied")}
        gate.push(inside){quiet}
        gate.close(first)
        gate.push(inside){fatalError("released PCM copied")}
        precondition(gate.arm(second,at:200){_ in seen.withLock{$0.append(2)}})
        gate.close(first)
        gate.push(inside){fatalError("previous press leaked")}
        gate.push(AVAudioTime(hostTime:201)){quiet}
        gate.close()
        gate.push(AVAudioTime(hostTime:202)){fatalError("shutdown PCM copied")}
        precondition(seen.withLock{$0} == [1,2])
        print("PASS idle / key boundaries / stale release / consecutive presses / shutdown")
        let blank=try WhisperCapture(format:mono)
        blank.append(quiet)
        let result=try await blank.transcribe(model:model)
        precondition(result.isEmpty)
        precondition(blank.emptyReason.contains("無音"))
        precondition(WhisperCapture.rejection([])?.contains("届く前") == true)
        precondition(WhisperCapture.rejection(Array(repeating:Float(0),count:416)[...])?.contains("26 ms") == true)
        print("PASS silence / no frames / Bluetooth short input")
        var noise = (0..<16000).map {Float($0 % 2 == 0 ? 0.004 : -0.004)}
        noise[500] = 0.7
        precondition(!WhisperCapture.hasSpeech(noise[...]))
        noise.replaceSubrange(3200..<6400,with:noise[3200..<6400].map{$0*8})
        precondition(WhisperCapture.hasSpeech(noise[...]))
        let low = noise.enumerated().map { $0.offset == 500 ? Float(0):$0.element*0.05 }
        precondition(WhisperCapture.rejection(low[...]) == nil)
        print("PASS steady noise / transient / modulated signal")
        var cancellationTested=false
        for path in [CommandLine.arguments[2]] + Array(CommandLine.arguments.dropFirst(2)) {
            let file=try AVAudioFile(forReading:URL(fileURLWithPath:path))
            let stream=try WhisperCapture(format:file.processingFormat)
            var shown=false
            while file.framePosition < file.length {
                let input=AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:2048)!
                try file.read(into:input)
                precondition(input.frameLength>0)
                stream.append(input)
                if cancellationTested && !shown && file.framePosition > file.length*2/3 && file.framePosition<file.length {
                    guard let part=try await stream.preview(model:model,after:0),!part.text.isEmpty else {fatalError("missing preview")}
                    print("PASS partial before end",part.text)
                    let stale=try await stream.preview(model:model,after:part.count)
                    precondition(stale==nil)
                    shown=true
                }
            }
            if !cancellationTested {
                cancellationTested=true
                let job=Task { () throws -> String in
                    try Task.checkCancellation()
                    return try await stream.transcribe(model:model)
                }
                try await Task.sleep(for:.milliseconds(50))
                job.cancel()
                do {
                    _=try await job.value
                    fatalError("cancelled audio returned a transcript")
                } catch is CancellationError {
                    print("PASS cancel / no transcript")
                }
                continue
            }
            precondition(shown)
            let start=ContinuousClock.now
            let text=try await stream.transcribe(model:model)
            print("Whisper",file.processingFormat.sampleRate,start.duration(to:.now),text)
            guard text.contains("修正") && text.contains("行") else {throw Failure("recognition mismatch")}
        }
    }
}
