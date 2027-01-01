#if DJI_REPORT_TEST
import Foundation

// Button-only adaptation of Misakago/dji-vibe-mic's Radio.swift (MIT, DJI-LICENSE).
// Consume the stream in place. Keep framing counters and control bytes only.
struct DJIReports {
    private var stage=0, frames=0, payload=0, offset=0
    private var mic3=false
    private(set) var mic3Packets=0
    private var controls=[UInt8]()
    private var pending=[UInt8]()
    private var last:UInt8?
    private var armed=false
    private var held=0
    private var priorTime:Double?
    private(set) var reports=0
    private(set) var taps=0
    private mutating func resetGesture() {
        controls.removeAll(keepingCapacity:true)
        last=nil;armed=false;held=0
    }
    mutating func read(_ bytes:UnsafeRawBufferPointer,now:Double) {
        if let priorTime,now-priorTime>0.4 {stage=0;resetGesture()}
        priorTime=now
        for byte in bytes {
            switch stage {
            case 0:
                if byte==0xaa {stage=1} else {resetGesture()}
            case 1:
                frames=Int(byte)>>2
                mic3 = byte==0x42
                if frames>8 && !mic3 {stage=0;resetGesture();continue}
                if mic3 {frames=0}
                payload=frames*125+Int(byte&3)*256
                stage=2
            case 2:
                payload+=Int(byte);offset=0
                pending.removeAll(keepingCapacity:true)
                stage=3
            default:
                if offset<payload {
                    if offset<frames*125 {
                        switch offset%125 {
                        case 6,10,11,12:pending.append(byte)
                        default:break
                        }
                    }
                    offset+=1
                } else {
                    stage=0
                    guard byte==0xa5 else {resetGesture();continue}
                    if mic3 {
                        if payload==625 {mic3Packets+=1}
                        resetGesture()
                        continue
                    }
                    for index in 0..<frames {
                        let i=index*4
                        guard pending[i]==0x55,pending[i+1]==0x10 else {resetGesture();continue}
                        let seq=pending[i+3]
                        if let last,seq != last &+ 1 {resetGesture()}
                        last=seq
                        let control=pending[i+2]
                        if controls.isEmpty && control != 0x55 {resetGesture();continue}
                        controls.append(control)
                        guard controls.count==22 else {continue}
                        var crc:UInt8=0x77
                        for octet in controls.dropFirst(10) {
                            crc ^= octet
                            for _ in 0..<8 {crc=(crc>>1) ^ (crc&1==0 ? 0:0x8c)}
                        }
                        guard controls[1]&127==22,controls[7]==1,controls[8]==0x77,
                              controls[9]==crc,controls[12]<2 else {
                            let tail=controls.dropFirst().drop(while:{$0 != 0x55})
                            resetGesture();controls=Array(tail);continue
                        }
                        reports+=1
                        if controls[12]==0 {
                            if armed && (1...8).contains(held) {taps+=1}
                            armed=true;held=0
                        } else if armed {held+=1}
                        controls.removeAll(keepingCapacity:true)
                    }
                }
            }
        }
    }
}
#endif
