import Foundation

// Per-run connection to the bundled daemon. Closing the pipes only detaches.
final class AgentChannel {
    struct Dispatch:Codable {
        let thread:String
        let host,marker,previous:String?
        let editing:Bool
    }
    struct Frame:Decodable {
        let token:String
        let data,dispatch:Data?
        let done:Bool
        let next,from,consumed:Int
    }
    private let process=Process(),input=Pipe(),output=Pipe()
    private let run:String,kind:String,path:String
    private var boot="",token=""
    private var seq=0
    private(set) var offset=0
    private(set) var replayThrough=0
    private(set) var ended=false

    init(run:String,kind:String,path:String) throws {
        self.run=run;self.kind=kind;self.path=path
        guard let executable=Bundle.main.executableURL else {throw Failure("アプリを確認できません。")}
        process.executableURL=executable.deletingLastPathComponent().appendingPathComponent("takt-server")
        process.arguments=["connect",TaktLocal.runtime+"/server.sock"]
        process.standardInput=input;process.standardOutput=output;process.standardError=FileHandle.nullDevice
        try process.run()
        struct Hello:Decodable {let boot:String;let methods:[String]}
        let hello=try exchange(Hello.self,["method":"hello"])
        guard hello.methods.contains("agent.start") else {throw Failure("Takt Server の更新が必要です。")}
        boot=hello.boot
    }
    deinit {
        try? input.fileHandleForWriting.close()
        if process.isRunning {process.terminate()}
    }
    private func exchange<T:Decodable>(_ type:T.Type,_ fields:[String:Any])throws -> T {
        var row=fields
        let id=UUID().uuidString
        row["id"]=id
        let data=try JSONSerialization.data(withJSONObject:row)
        guard data.count<1_000_000 else {throw Failure("送信量の上限を超えました。")}
        try input.fileHandleForWriting.write(contentsOf:data+Data([10]))
        var reply=Data()
        while reply.last != 10 {
            let chunk=output.fileHandleForReading.availableData
            guard !chunk.isEmpty,reply.count+chunk.count<1_000_000 else {throw Failure("Takt Server の応答が途切れました。")}
            reply.append(chunk)
        }
        let value=try JSONDecoder().decode(TaktLocal.Reply<T>.self,from:reply)
        guard value.id==id,let result=value.result else {
            switch value.error {
            case "agent_busy":throw Failure("別の画面がこの実行に接続中です。")
            case "agent_unavailable":throw Failure("サーバーに元の実行がありません。質問は再送していません。")
            case "launch_failed":throw Failure(kind+" を起動できません。")
            case "output_limit":throw Failure("応答の上限を超えました。")
            default:throw Failure("Takt Server で実行を確認できません。")
            }
        }
        return result
    }
    private func rpc(_ method:String,_ fields:[String:Any]=[:])throws ->Frame{
        var row:[String:Any]=["method":"agent."+method,"boot":boot,"token":token,"run":run,"kind":kind,"path":path]
        row.merge(fields){_,new in new}
        let frame=try exchange(Frame.self,row)
        token=frame.token;seq=frame.next
        return frame
    }
    func start(_ args:[String])throws {_ = try rpc("start",["args":args])}
    func attach()throws ->Dispatch{
        let frame=try rpc("attach")
        guard let data=frame.dispatch,frame.from>0,frame.consumed>=frame.from else {throw Failure("元の送信を確認できません。再送は行いません。")}
        offset=frame.from;replayThrough=frame.consumed
        return try JSONDecoder().decode(Dispatch.self,from:data)
    }
    func write(_ lines:[String],consumed:Int,dispatch:Dispatch?=nil)throws {
        guard !lines.isEmpty else{return}
        let data=Data((lines.joined(separator:"\n")+"\n").utf8)
        var fields:[String:Any]=["input":data.base64EncodedString(),"sequence":seq,"offset":consumed]
        if let dispatch {fields["dispatch"]=try JSONEncoder().encode(dispatch).base64EncodedString()}
        _ = try rpc("write",fields)
    }
    func read()throws ->Data{
        let frame=try rpc("read",["offset":offset])
        let data=frame.data ?? Data()
        offset+=data.count;ended=frame.done
        return data
    }
    func stop(){_ = try? rpc("close")}
}
