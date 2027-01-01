import SwiftUI

/// The host and worktree are stable local registration IDs, never a display name.
@MainActor struct CompanionDiagrams {
    struct Scope: Codable {
        let host, worktree: UUID
        let thread: String
    }
    struct Camera: Codable, Equatable {
        var zoom = 1.0
        var x = 0.0
        var y = 0.0
        var node: String?
    }
    struct Entry: Identifiable {
        let id: UUID
        let parent: UUID?
        let title: String
        let bookmarked: Bool
    }
    struct Snapshot {
        let diagram: Artifact
        let revisions: [String:String] // relative path -> content version at creation
        let camera: Camera
    }
    private let db: Connection
    private let scope: String

    init(db: Connection, scope: Scope) throws {
        guard !scope.thread.isEmpty else { throw Failure("会話が未指定です。") }
        self.db = db
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        self.scope = String(decoding: try encoder.encode(scope), as: UTF8.self)
        try db.run("""
            CREATE TABLE IF NOT EXISTS companion_diagrams(
                seq INTEGER PRIMARY KEY, scope TEXT NOT NULL, id TEXT NOT NULL UNIQUE,
                parent TEXT, title TEXT NOT NULL, artifact TEXT NOT NULL, revisions TEXT NOT NULL,
                camera TEXT NOT NULL, bookmark INTEGER NOT NULL DEFAULT 0,
                created TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
                UNIQUE(scope,id), FOREIGN KEY(scope,parent) REFERENCES companion_diagrams(scope,id))
            """)
        try db.run("CREATE INDEX IF NOT EXISTS companion_diagram_order ON companion_diagrams(scope,seq)")
        try db.run("""
            CREATE TABLE IF NOT EXISTS companion_diagram_cursor(
                scope TEXT PRIMARY KEY, id TEXT NOT NULL,
                FOREIGN KEY(scope,id) REFERENCES companion_diagrams(scope,id))
            """)
    }

    private func json<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    }

    @discardableResult
    func append(_ payload: String, revisions: [String:String], parent: UUID? = nil, selectNew: Bool = true) throws -> UUID {
        guard let diagram = Artifact.decode(payload), diagram.format == "diagram",
              Set(diagram.content.nodes.compactMap(\.file)) == Set(revisions.keys),
              revisions.values.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 256 }) else {
            throw Failure("図解または参照先の版が不正です。")
        }
        let id = UUID()
        return try db.transaction {
            if let parent { try require(parent) }
            try db.run("""
                INSERT INTO companion_diagrams(scope,id,parent,title,artifact,revisions,camera)
                VALUES(?,?,NULLIF(?,''),?,?,?,?)
                """, [scope,id.uuidString,parent?.uuidString ?? "",diagram.title,
                      payload,try json(revisions),try json(Camera())])
            if selectNew { try select(id) }
            return id
        }
    }

    private func require(_ id: UUID) throws {
        guard try !db.run("SELECT 1 FROM companion_diagrams WHERE scope=? AND id=?",
                          [scope,id.uuidString]).isEmpty else { throw Failure("この会話に図解がありません。") }
    }

    // Filter inside SQLite. Only the current file's metadata crosses into Swift.
    func references(to path:String) throws -> [[String]] {
        try db.run("""
            SELECT d.id, n.value ->> '$.id', d.title, n.value ->> '$.label',
                   coalesce(n.value ->> '$.line',1), n.value ->> '$.endLine', r.value
            FROM companion_diagrams AS d,
                 json_each(d.artifact,'$.content.nodes') AS n, json_each(d.revisions) AS r
            WHERE d.scope=? AND r.key=? AND n.value ->> '$.file'=r.key
            ORDER BY d.seq DESC,n.key
            """,[scope,path])
    }

    func entries() throws -> [Entry] {
        try db.run("SELECT id,parent,title,bookmark FROM companion_diagrams WHERE scope=? ORDER BY seq",
                   [scope]).map { row in
            guard let id = UUID(uuidString: row[0]) else { throw Failure("図解 ID が不正です。") }
            return Entry(id:id,parent:UUID(uuidString:row[1]),title:row[2],bookmarked:row[3]=="1")
        }
    }

    func current() throws -> UUID? {
        try db.run("SELECT id FROM companion_diagram_cursor WHERE scope=?", [scope]).first
            .flatMap { UUID(uuidString:$0[0]) }
    }

    func select(_ id: UUID) throws {
        try require(id)
        try db.run("""
            INSERT INTO companion_diagram_cursor(scope,id) VALUES(?,?)
            ON CONFLICT(scope) DO UPDATE SET id=excluded.id
            """,[scope,id.uuidString])
    }

    func snapshot(_ id: UUID) throws -> Snapshot {
        guard let row = try db.run("SELECT artifact,revisions,camera FROM companion_diagrams WHERE scope=? AND id=?",
                                   [scope,id.uuidString]).first, let diagram = Artifact.decode(row[0])
        else { throw Failure("図解を開けません。") }
        let decoder = JSONDecoder()
        return Snapshot(diagram:diagram,
                        revisions:try decoder.decode([String:String].self,from:Data(row[1].utf8)),
                        camera:try decoder.decode(Camera.self,from:Data(row[2].utf8)))
    }

    func save(_ camera: Camera, for id: UUID) throws {
        let page = try snapshot(id)
        guard camera.zoom.isFinite, camera.zoom > 0, camera.x.isFinite, camera.y.isFinite,
              camera.node == nil || page.diagram.content.nodes.contains(where: { $0.id == camera.node })
        else { throw Failure("図の表示位置または選択が不正です。") }
        try db.run("UPDATE companion_diagrams SET camera=? WHERE scope=? AND id=?",
                   [try json(camera),scope,id.uuidString])
    }

    func toggleBookmark(_ id: UUID) throws {
        try require(id)
        try db.run("UPDATE companion_diagrams SET bookmark=1-bookmark WHERE scope=? AND id=?",[scope,id.uuidString])
    }
}

/// The panel owner routes select and bookmark through its command registry.
struct CompanionDiagramHistoryBar: View {
    let entries: [CompanionDiagrams.Entry]
    let current: UUID
    let select: (UUID) -> Void
    let bookmark: (UUID) -> Void

    var body: some View {
        if let i = entries.firstIndex(where: { $0.id == current }) {
            HStack(spacing: 10) {
                Button("古い図", systemImage:"chevron.left") { if i > 0 { select(entries[i-1].id) } }
                    .labelStyle(.iconOnly).disabled(i == 0)
                Menu {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { n, item in
                        Button { select(item.id) } label: {
                            Label("\(n+1)  \(item.title)" + (item.bookmarked ? "  ★" : ""),
                                  systemImage: n == i ? "checkmark" : item.parent == nil ? "rectangle" : "arrow.turn.down.right")
                        }
                    }
                } label: { Text("\(i+1) / \(entries.count)").monospacedDigit() }
                .fixedSize().accessibilityLabel("図解履歴")
                Button("新しい図", systemImage:"chevron.right") { if i+1 < entries.count { select(entries[i+1].id) } }
                    .labelStyle(.iconOnly).disabled(i+1 == entries.count)
                Spacer()
                Button(entries[i].bookmarked ? "ブックマーク解除" : "ブックマーク",
                       systemImage: entries[i].bookmarked ? "bookmark.fill" : "bookmark") { bookmark(current) }
                    .labelStyle(.iconOnly)
            }
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { value in
                let delta = value.translation
                guard abs(delta.width) > 1.5 * abs(delta.height) else { return }
                let target = i + (delta.width < 0 ? 1 : -1)
                if entries.indices.contains(target) { select(entries[target].id) }
            })
        }
    }
}
