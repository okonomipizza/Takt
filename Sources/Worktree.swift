import Foundation

struct Alternative:Equatable,Sendable,Identifiable {
    let id:String
    let host:String
    let workspace:String
    let branch:String
    var destination:URL {
        URL(fileURLWithPath:workspace,isDirectory:true).deletingLastPathComponent()
            .appendingPathComponent("Takt-"+id,isDirectory:true)
    }
    func validate(host actual:String,workspace path:String) throws {
        let failure = Failure("別案の作業ツリーを確認できません。元の作業場所には切り替えません。")
        guard UUID(uuidString:id) != nil,actual==host,path==workspace,path.hasPrefix("/"),path != "/" else {throw failure}
        let base = URL(fileURLWithPath:path,isDirectory:true).resolvingSymlinksInPath()
        let tree = destination.resolvingSymlinksInPath()
        guard tree.path == base.deletingLastPathComponent().appendingPathComponent("Takt-"+id,isDirectory:true).path else {throw failure}
        let admin = base.appendingPathComponent(".git/worktrees/Takt-"+id,isDirectory:true)
        func pointer(_ url:URL) throws -> String {
            guard url.resolvingSymlinksInPath().path == url.path,
                  (try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 8193 <= 8192,
                  let line = try? String(contentsOf:url,encoding:.utf8) else {throw failure}
            return line.trimmingCharacters(in:.newlines)
        }
        let marker = tree.appendingPathComponent(".git")
        let forward = try pointer(marker)
        let reverse = try pointer(admin.appendingPathComponent("gitdir"))
        guard forward.hasPrefix("gitdir: /"),reverse.hasPrefix("/"),
              URL(fileURLWithPath:String(forward.dropFirst(8))).resolvingSymlinksInPath().path == admin.path,
              URL(fileURLWithPath:reverse).resolvingSymlinksInPath().path == marker.path else {throw failure}
    }
}

extension Rex {
    func createAlternative(_ plan:Alternative,session:String) throws {
        let snapshot = try connect()
        guard snapshot.session == session,snapshot.host == plan.host else {throw Failure("接続先が変わりました。")}
        try addWorktree(plan,session:session)
    }

    func addWorktree(_ plan:Alternative,session:String) throws {
        guard UUID(uuidString:plan.id) != nil,plan.workspace.hasPrefix("/"),plan.workspace != "/" else {throw Failure("作業場所が不正です。")}
        let base = URL(fileURLWithPath:plan.workspace,isDirectory:true).resolvingSymlinksInPath()
        let target = base.deletingLastPathComponent().appendingPathComponent("Takt-"+plan.id)
        guard FileManager.default.fileExists(atPath:base.appendingPathComponent(".git/HEAD").path),
              !FileManager.default.fileExists(atPath:target.path) else {throw Failure("Git のルートフォルダと作成先を確認してください。")}
        _ = try call(["run","-s",session,"--shell=none","--focus=false","--wait","--json","--",
                      "/usr/bin/git","-C",base.path,"-c","core.hooksPath=/dev/null","-c","core.fsmonitor=false",
                      "worktree","add","--detach",target.path,"HEAD"])
        try plan.validate(host:plan.host,workspace:plan.workspace)
    }
}
