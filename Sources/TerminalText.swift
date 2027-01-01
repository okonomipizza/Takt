import Foundation

enum TerminalText {
    static func render(_ raw:String)->String {
        #if TAKT_GHOSTTY
        guard !raw.isEmpty else {return ""}
        // Agent pipes use LF. A PTY normally supplies CRLF.
        let input = Array(raw.replacingOccurrences(of:"\r\n",with:"\n")
            .replacingOccurrences(of:"\n",with:"\r\n").utf8)
        var buffer = [UInt8](repeating:0,count:256*1024)
        let capacity = buffer.count
        let n = takt_vt_text(input,input.count,&buffer,capacity)
        guard n >= 0,n <= capacity else {return raw}
        var text = String(decoding:buffer.prefix(n),as:UTF8.self)
        while text.last == "\n" {text.removeLast()}
        if raw.hasSuffix("\n") {text.append("\n")}
        return text
        #else
        return raw
        #endif
    }
}
