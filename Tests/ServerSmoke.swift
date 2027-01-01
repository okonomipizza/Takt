import Foundation
struct Failure:Error {init(_ description:String){}}

@main struct ServerSmoke {
    typealias Object = [String:Any]
    static func main() async throws {
        let binary = URL(fileURLWithPath:CommandLine.arguments[1])
        let root = URL(fileURLWithPath:"/private/tmp/takt-"+UUID().uuidString,isDirectory:true)
        let fm = FileManager.default
        try fm.createDirectory(at:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer {try? fm.removeItem(at:root)}
        let socket = root.appendingPathComponent("s").path
        try "日本語".write(to:root.appendingPathComponent("Example.swift"),atomically:true,encoding:.utf8)
        func batch(_ args:[String],_ query:Object)throws->[Object]{
            let p = Process(),input = Pipe(),output = Pipe()
            p.executableURL = binary
            p.arguments = args
            p.standardInput = input
            p.standardOutput = output
            try p.run()
            for row in [["id":"hello","method":"hello"] as Object,query] {
                try input.fileHandleForWriting.write(contentsOf:JSONSerialization.data(withJSONObject:row)+Data([10]))
            }
            try input.fileHandleForWriting.close()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            precondition(p.terminationStatus==0)
            return try data.split(separator:10).map{try JSONSerialization.jsonObject(with:Data($0)) as! Object}
        }
        let read:Object = ["method":"read","id":"r","path":"Example.swift"]
        let local = try batch(["stdio",root.path],read)
        precondition(local[1]["result"] as? String=="日本語")
        let daemon = Process()
        daemon.executableURL = binary
        daemon.arguments = ["daemon",socket,root.path]
        #if SHELL_TEST
        daemon.environment = ProcessInfo.processInfo.environment.merging(["ZDOTDIR":root.path,"HISTFILE":"/dev/null"]){_,new in new}
        #endif
        try daemon.run()
        defer {if daemon.isRunning {daemon.terminate()};daemon.waitUntilExit()}
        for _ in 0..<100 where !fm.fileExists(atPath:socket){try await Task.sleep(for:.milliseconds(20))}
        #if SHELL_TEST
        let shellTarget = ShellTarget(root:root,session:"fixture")
        let old = ShellSession(shellTarget)
        try await old.attach()
        _ = try await old.step(cols:80,rows:20)
        _ = try await old.step(cols:80,rows:20,keys:Data("export TAKT_CHECK=314\r".utf8))
        await old.disconnect()
        let resumed = ShellSession(shellTarget)
        try await resumed.attach()
        _ = try await resumed.step(cols:80,rows:20)
        _ = try await resumed.step(cols:90,rows:26)
        var terminal = try await resumed.step(cols:90,rows:26,keys:Data("stty size; echo 答え=$TAKT_CHECK; exit 3\r".utf8))
        for _ in 0..<100 where terminal?.exit==nil {
            try await Task.sleep(for:.milliseconds(40))
            terminal = try await resumed.step(cols:90,rows:26)
        }
        guard let terminal,terminal.exit==3,terminal.text.contains("答え=314"),terminal.text.contains("26 90") else {fatalError("terminal reconnect")}
        _ = try await resumed.step(cols:90,rows:26,close:true)
        await resumed.disconnect()
        print("PASS Swift → Go PTY → libghostty / reconnect / resize / UTF-8 / exit")
        #endif
        let connect = ["connect",socket]
        let greeting = try batch(connect,read)
        precondition(greeting[1]["result"] as? String=="日本語")
        let boot = (greeting[0]["result"] as! Object)["boot"] as! String
        let job:Object = ["method":"start","id":"start","boot":boot,"run":"test","args":["/bin/sh","-c","echo once >> counter; sleep 0.5; echo 完了; exit 7"]]
        let first = try batch(connect,job)
        precondition((first[1]["result"] as! Object)["exit"] is NSNull)
        try await Task.sleep(for:.milliseconds(800))
        let replay = try batch(connect,job)
        let result = replay[1]["result"] as! Object
        precondition(result["exit"] as? Int==7)
        precondition(Data(base64Encoded:result["output"] as! String)==Data("完了\n".utf8))
        let count = try String(contentsOf:root.appendingPathComponent("counter"),encoding:.utf8)
        precondition(count=="once\n")
        let denied = try batch(connect,["id":"old","method":"start","run":"test2","boot":"stale","args":["false"]])
        precondition(denied[1]["error"] as? String=="stale_boot")
        print("PASS Swift → Go / stdio and daemon / reconnect / UTF-8 / exit 7 / no duplicate / stale boot")
    }
}
