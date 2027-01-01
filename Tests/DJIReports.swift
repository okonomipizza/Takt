import Foundation

@main struct ButtonTest {
    static func main() {
        var sequence:UInt8=244
        func report(_ down:Bool,broken:Bool=false)->[UInt8] {
            var control=[UInt8](repeating:0,count:22)
            control[0]=0x55;control[1]=22;control[7]=1;control[8]=0x77;control[12]=down ? 1:0
            var crc:UInt8=0x77
            for b in control.dropFirst(10) {
                crc ^= b
                for _ in 0..<8 {crc=(crc>>1) ^ (crc&1==1 ? 0x8c:0)}
            }
            control[9]=broken ? crc ^ 1:crc
            var result:[UInt8]=[]
            for byte in control {
                var frame=[UInt8](repeating:0,count:125)
                frame[6]=0x55;frame[10]=0x10;frame[11]=byte;frame[12]=sequence
                sequence &+= 1
                result += [0xaa,4,0]+frame+[0xa5]
            }
            return result
        }
        var parser=DJIReports()
        func feed(_ bytes:[UInt8],_ time:Double=1) {
            for i in stride(from:0,to:bytes.count,by:17) {
                Array(bytes[i..<min(i+17,bytes.count)]).withUnsafeBytes {parser.read($0,now:time)}
            }
        }
        feed(report(true));feed(report(false))
        precondition(parser.taps==0)
        feed(report(true));feed(report(false))
        precondition(parser.taps==1)
        feed(report(true,broken:true));feed(report(false))
        feed(report(true));feed(report(false),2)
        precondition(parser.taps==1)
        for _ in 0..<100 {
            var nonButton=[UInt8](repeating:0,count:625)
            for frame in 0..<5 {nonButton[frame*125+121]=UInt8.random(in:0...255)}
            feed([0xaa,0x42,0x71]+nonButton+[0xa5],2)
        }
        precondition(parser.taps==1 && parser.mic3Packets==100)
        print("PASS button reports / split / wrap / release / invalid checksum / stale / Mic 3 unsupported format")
    }
}
