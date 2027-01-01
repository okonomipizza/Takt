import Foundation

func checkReleases() throws {
    try verifyArchivePair()
    let source = ReleaseSource("Example/Takt")!
    for invalid in ["../other","https://example.com","a/..","a/b?x=1","a/b#frag","a/b/c","/b","x/"] {
        precondition(ReleaseSource(invalid) == nil)
    }
    let body = Data(#"{"tag_name":"v0.10.0","draft":false,"prerelease":false,"html_url":"https://example.invalid"}"#.utf8)
    let next = try source.inspect(body,installed:"0.9.9")
    precondition(next == "v0.10.0" && source.link(next!)?.absoluteString == "https://github.com/Example/Takt/releases/tag/v0.10.0")
    let older = try source.inspect(body,installed:"0.11.0")
    precondition(older == nil && source.link("v1.0.0/other") == nil)
    for invalid in ["1.0-beta","v1.2.3-rc.1","-1.0.0","01.0.0","1..0"] {precondition(ReleaseVersion(invalid) == nil)}
    do {
        _ = try source.inspect(Data(#"{"tag_name":"v2.0.0","draft":false,"prerelease":true}"#.utf8),installed:"1.0.0")
        fatalError("pre-release accepted")
    } catch is Failure {}
    let suite = "TaktReleaseFixture."+UUID().uuidString
    let defaults = UserDefaults(suiteName:suite)!
    defer {defaults.removePersistentDomain(forName:suite)}
    let then = Date(timeIntervalSince1970:1700000000)
    let cache = ReleaseReminder(defaults:defaults,source:source)
    cache.record(next,installed:"0.9.9",at:then)
    let reopened = ReleaseReminder(defaults:UserDefaults(suiteName:suite)!,source:source)
    precondition(reopened.action(installed:"0.9.9",at:then.addingTimeInterval(1)) == .show("v0.10.0"))
    precondition(reopened.action(installed:"0.10.0",at:then) == .check)
    let another = ReleaseReminder(defaults:defaults,source:ReleaseSource("Example/Other")!)
    precondition(another.action(installed:"0.9.9",at:then) == .check)
    reopened.postpone(at:then.addingTimeInterval(600))
    precondition(cache.action(installed:"0.9.9",at:then.addingTimeInterval(86400)) == .quiet)
    precondition(cache.action(installed:"0.9.9",at:then.addingTimeInterval(87000)) == .check)
    precondition(cache.action(installed:"0.9.9",at:then.addingTimeInterval(-1)) == .check)
    cache.record(nil,installed:"0.9.9",at:then)
    precondition(cache.action(installed:"0.9.9",at:then) == .quiet)
    print("PASS stable notification / reopen / 24-hour delay / clock reversal / repository and version isolation")
    print("PASS stable release ordering / pinned GitHub URL / invalid inputs")
}

private func verifyArchivePair() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
    defer {try? FileManager.default.removeItem(at:dir)}
    for variant in ["","-unnotarized","-local"] {
        let zip = dir.appendingPathComponent("Takt-1.2.3-arm64"+variant+".zip")
        let sum = zip.appendingPathExtension("sha256")
        let line = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad  "+zip.lastPathComponent+"\n"
        try Data("abc".utf8).write(to:zip)
        try Data(line.utf8).write(to:sum)
        let result = try ReleaseArchive.inspect([sum,zip],expected:"v1.2.3")
        precondition(result.variant == variant && result.version == "1.2.3")
        precondition((try? ReleaseArchive.inspect([zip],expected:nil)) == nil)
        precondition((try? ReleaseArchive.inspect([zip,sum],expected:"1.2.4")) == nil)
        try Data((line+line).utf8).write(to:sum)
        precondition((try? ReleaseArchive.inspect([zip,sum],expected:nil)) == nil)
        try Data(line.utf8).write(to:sum)
        try Data("abd".utf8).write(to:zip)
        precondition((try? ReleaseArchive.inspect([zip,sum],expected:nil)) == nil)
    }
    print("PASS release checksums / variants / stale tag / corrupt data / duplicate manifest")
}
