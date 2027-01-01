import Foundation

struct LineIndex {
    let starts:[Int]
    let length:Int
    init(_ text:String) {
        let source = text as NSString
        length = source.length
        var offsets = [Int]()
        var offset = 0
        while offset < source.length {
            offsets.append(offset)
            offset = NSMaxRange(source.lineRange(for:NSRange(location:offset,length:0)))
        }
        starts = offsets
    }
    func line(at offset:Int) -> Int {
        var low = 0, high = starts.count
        while low < high {
            let mid = low + (high-low)/2
            if starts[mid] <= offset {low = mid+1} else {high = mid}
        }
        return max(0,low-1)
    }
    func selection(_ anchor:Int,_ end:Int) -> NSRange? {
        guard starts.indices.contains(anchor),starts.indices.contains(end) else {return nil}
        let first = starts[min(anchor,end)], next = max(anchor,end)+1
        return NSRange(location:first,length:(next < starts.count ? starts[next]:length)-first)
    }
}
