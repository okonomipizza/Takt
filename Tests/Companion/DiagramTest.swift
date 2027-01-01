import SwiftUI

@main struct DiagramTest {
    @MainActor static func main() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:tmp,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:tmp) }
        let url = tmp.appendingPathComponent("test.sqlite")
        let host = UUID(), tree = UUID()
        typealias Store = CompanionDiagrams
        let a = Store.Scope(host:host,worktree:tree,thread:"A")
        let payload = #"{"schemaVersion":1,"type":"artifact","format":"diagram","id":"same","title":"曲送り","content":{"nodes":[{"id":"skip","label":"曲送り","file":"sample.go","line":4}],"edges":[]}}"#
        let camera = Store.Camera(zoom:1.75,x:37,y:54,node:"skip")
        func write() throws -> [UUID] {
            let db = try Connection(url)
            try db.run("PRAGMA foreign_keys=ON")
            let store = try Store(db:db,scope:a)
            let first = try store.append(payload,revisions:["sample.go":"v1"])
            try store.save(camera,for:first)
            try store.toggleBookmark(first)
            let second = try store.append(payload,revisions:["sample.go":"v2"],parent:first)
            try store.select(first)
            let third = try store.append(payload,revisions:["sample.go":"v3"],parent:first)
            try store.select(second)
            let links = try store.references(to:"sample.go")
            precondition(links.count == 3 && links[0][6] == "v3")
            for other in [Store.Scope(host:host,worktree:tree,thread:"B"),
                          Store.Scope(host:UUID(),worktree:tree,thread:"A"),
                          Store.Scope(host:host,worktree:UUID(),thread:"A")] {
                let isolated = try Store(db:db,scope:other)
                let empty = try isolated.entries()
                precondition(empty.isEmpty)
                precondition((try? isolated.select(first)) == nil)
                precondition((try? isolated.append(payload,revisions:["sample.go":"v4"],parent:first)) == nil)
            }
            precondition((try? store.append(payload,revisions:[:])) == nil)
            return [first,second,third]
        }
        let ids = try write()
        let store = try Store(db:Connection(url),scope:a)
        let entries = try store.entries()
        let cursor = try store.current()
        precondition(entries.map(\.id) == ids && Set(ids).count == 3 && cursor == ids[1])
        precondition(entries[0].bookmarked && entries[1].parent == ids[0] && entries[2].parent == ids[0])
        let prior = try store.snapshot(ids[0])
        precondition(prior.camera == camera && prior.revisions["sample.go"] == "v1")
        let next = try store.snapshot(ids[1])
        precondition(next.camera == Store.Camera() && next.revisions["sample.go"] == "v2")
        let link = prior.diagram.content.nodes[0].sourceLink
        precondition(link?.path == "sample.go" && link?.lines == 4...4)
        print("PASS UUID / parent / cursor / bookmark / camera / reference / isolation / reopen")
    }
}
