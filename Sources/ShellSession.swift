#if TAKT_GHOSTTY
import Foundation
import CryptoKit
import Darwin

struct ShellTarget:Identifiable,Sendable {
    let root:URL
    let session:String
    var id:String {
        SHA256.hash(data:Data((session+"\u{0}"+root.path).utf8)).map{String(format:"%02x",$0)}.joined()
    }
}
struct ShellPage:Sendable {
    var text:String
    var caret:Int
    var exit:Int?
    var truncated:Bool
}
private final class VTBuffer {
    let handle:UnsafeMutableRawPointer
    init(_ cols:UInt16,_ rows:UInt16)throws {
        guard let p = takt_screen_new(cols,rows) else {throw Failure("端末を作成できません。")}
        handle = p
    }
    deinit {takt_screen_free(handle)}
}

actor ShellSession {
    private let target:ShellTarget
    private let task = Process(),send = Pipe(),receive = Pipe()
    private var boot = "",token = ""
    private var offset:Int64 = 0
    private var width:UInt16 = 0,height:UInt16 = 0
    private var screen:VTBuffer?
    private var truncated = false
    init(_ target:ShellTarget){self.target=target}
    private struct Reply<T:Decodable>:Decodable {let id:String;let result:T?}
    private struct Hello:Decodable {let boot:String;let methods:[String]}
    private struct Frame:Decodable {let token:String;let end:Int64;let data:Data?;let exit:Int?;let reset:Bool}
    private func exchange<T:Decodable>(_ type:T.Type,_ fields:[String:Any])throws -> T {
        var payload = fields
        let id = UUID().uuidString
        payload["id"] = id
        try send.fileHandleForWriting.write(contentsOf:JSONSerialization.data(withJSONObject:payload)+Data([10]))
        var data = Data()
        while data.last != 10 {
            let part = receive.fileHandleForReading.availableData
            guard !part.isEmpty,data.count+part.count<524288 else {throw Failure("端末の接続が切れました。")}
            data.append(part)
        }
        let reply = try JSONDecoder().decode(Reply<T>.self,from:data)
        guard reply.id==id,let value = reply.result else {throw Failure("端末を確認できません。再接続してください。")}
        return value
    }
    func attach()throws {
        #if SHELL_TEST
        task.executableURL = URL(fileURLWithPath:CommandLine.arguments[1])
        task.arguments = ["connect",target.root.appendingPathComponent("s").path]
        #else
        _ = try TaktLocal.snapshot()
        task.executableURL = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("takt-server")
        task.arguments = ["connect",TaktLocal.runtime+"/server.sock"]
        #endif
        task.standardInput=send
        task.standardOutput=receive
        task.standardError=FileHandle.nullDevice
        try task.run()
        let hello = try exchange(Hello.self,["method":"hello"])
        guard hello.methods.contains("shell.open") else {throw Failure("サーバーの更新が必要です。")}
        boot=hello.boot
    }
    func disconnect(){
        try? send.fileHandleForWriting.close()
        if task.isRunning {task.terminate()}
    }
    func step(cols:UInt16,rows:UInt16,keys:Data=Data(),close:Bool=false)throws -> ShellPage? {
        let resize = width != cols || height != rows
        let method = close ? "close" : token.isEmpty ? "open" : !keys.isEmpty ? "write" : resize ? "resize":"read"
        let frame = try exchange(Frame.self,["method":"shell."+method,"boot":boot,"token":token,"run":target.id,
            "path":target.root.path,"cols":cols,"rows":rows,"offset":offset,"input":keys.base64EncodedString()])
        guard token.isEmpty || token == frame.token else {throw Failure("シェルが変更されました。")}
        token=frame.token
        offset=frame.end
        if method != "write" {width=cols;height=rows}
        if frame.reset {screen=nil;truncated=true}
        if screen == nil {screen=try VTBuffer(cols,rows)}
        let bytes = [UInt8](frame.data ?? Data())
        if bytes.isEmpty && !resize && frame.exit == nil {return nil}
        var cursor:[UInt16] = [0,0]
        let limit = 2*1024*1024
        var out = [UInt8](repeating:0,count:limit)
        let count = takt_screen_feed(screen!.handle,cols,rows,bytes,bytes.count,&out,limit,&cursor)
        guard (0...limit).contains(count) else {throw Failure("端末出力を表示できません。")}
        var text = String(decoding:out.prefix(count),as:UTF8.self)
        var lines=text.components(separatedBy:"\n")
        let row=max(0,lines.count-Int(rows))+Int(cursor[1])
        while lines.count<=row {lines.append("")}
        var cell=0,caret=lines.prefix(row).reduce(0){$0+$1.utf16.count+1}
        for character in lines[row] {
            let span=character.unicodeScalars.map{max(0,Int(wcwidth(Int32($0.value))))}.max() ?? 1
            if cell+span>Int(cursor[0]){break}
            cell+=span
            caret+=String(character).utf16.count
        }
        if cell<Int(cursor[0]) && caret==lines.prefix(row+1).reduce(0,{$0+$1.utf16.count+1})-1 {
            let padding=Int(cursor[0])-cell
            lines[row]+=String(repeating:" ",count:padding)
            caret+=padding
        }
        while lines.count>row+1 && lines.last=="" {lines.removeLast()}
        text=lines.joined(separator:"\n")
        return ShellPage(text:text,caret:caret,exit:frame.exit,truncated:truncated)
    }
}
#endif
