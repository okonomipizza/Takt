import Foundation
@main struct AgentReconnect {
    static func main()async throws {
        let args=CommandLine.arguments
        let root=URL(fileURLWithPath:args[1],isDirectory:true)
        let fixture=root.appendingPathComponent("fake-cli")
        let agent=Harness(rawValue:args[2])!
        let db=Notebook(url:root.appendingPathComponent("runs.sqlite"))
        let path=root.path
        let before=root.lastPathComponent=="before"
        let after=root.lastPathComponent=="after"
        let editing=before || after
        let client=Rex(fixtureHarness:fixture)
        let target=try await client.connect()
        let history=try db.history(path)
        let current=history.current!
        if args[3]=="begin" {
            if root.lastPathComponent=="Codex" {try await checkLocalReplacement(root)}
            let id=UUID().uuidString
            _=try db.history(path,.begin(current,id,"唯一の質問",agent,target.session,editing))
            let ledger=RunLedger(url:db.url,id:id)
            _=try await client.exchange(agent,root:root,session:target.session,prompt:"唯一の質問",editing:editing,ledger:ledger,review:{ _ in
                if before { _exit(42) }
                precondition(after)
                return true
            }){text,_ in
                if text=="前半"{_exit(42)}
            }
            fatalError("first process did not disconnect")
        }
        let run=history.runs[current.head]!
        let ledger=RunLedger(url:db.url,id:run.id)
        guard run.outcome=="pending" else {fatalError("not pending")}
        let result=try await client.exchange(agent,root:root,session:target.session,prompt:nil,resuming:run,editing:editing,ledger:ledger,review:{ _ in
            precondition(before)
            return false
        }){_,_ in}
        precondition(result.text=="前半後半")
        let saved=try db.history(path,.finish(current,run.id,result.text,.completed))
        precondition(saved.messages.map(\.body)==["唯一の質問","前半後半"])
        print("PASS",root.lastPathComponent,"process exit / reattach / complete / single question")
    }
}

private func checkLocalReplacement(_ root:URL) async throws {
    let marker=root.appendingPathComponent("launched")
    let fixture=root.appendingPathComponent("fixture")
    try """
    #!/bin/bash
    read -r init
    touch launched
    echo '{"id":1,"result":{"userAgent":"fixture"}}'
    read -r initialized
    read -r start
    echo '{"id":2,"result":{"thread":{"id":"t"}}}'
    if read -r prompt; then touch leaked; fi
    """.write(to:fixture,atomically:true,encoding:.utf8)
    try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:fixture.path)
    let rex = Rex(fixtureHarness:root.appendingPathComponent("fixture")) {args in
        switch args.first {
        case "api":return Data(#"{"host_id":"local"}"#.utf8)
        case "ls":return Data(#"{"sessions":[{"session_id":"s","label":"project"}]}"#.utf8)
        case "hosts":return Data(#"{"hosts":[]}"#.utf8)
        case "block":
            let block = FileManager.default.fileExists(atPath:marker.path) ? "other":"initial"
            return Data(#"{"blocks":[{"block_id":"\#(block)","host_id":"local","creator_name":"com.superlogical.terminal"}]}"#.utf8)
        default:fatalError("unexpected local call")
        }
    }
    do {
        _ = try await rex.ask(.codex,root:root,session:"s",prompt:"fixture-question",saveHost:"other"){_,_ in}
        fatalError("changed host")
    } catch is Failure {precondition(!FileManager.default.fileExists(atPath:marker.path))}
    do {
        _ = try await rex.ask(.codex,root:root,session:"s",prompt:"fixture-question"){_,_ in}
        fatalError("changed terminal")
    } catch let error as Failure {
        guard FileManager.default.fileExists(atPath:marker.path),error.localizedDescription.contains("実行開始時") else {throw error}
    }
    precondition(!FileManager.default.fileExists(atPath:root.appendingPathComponent("leaked").path))
    print("PASS local relay / wrong host before launch / changed block after handshake")
}
