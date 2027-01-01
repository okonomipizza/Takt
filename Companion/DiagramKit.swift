import SwiftUI

enum DiagramPattern: String, CaseIterable {
  case branch, sequence, architecture, state, dataflow, calls, layers, compare, model, impact
  var title: String {
    switch self {
    case .branch: "条件分岐"
    case .sequence: "シーケンス"
    case .architecture: "システム構成"
    case .state: "状態遷移"
    case .dataflow: "データフロー"
    case .calls: "呼び出しツリー"
    case .layers: "レイヤー"
    case .compare: "変更前後"
    case .model: "データモデル"
    case .impact: "変更の影響"
    }
  }
  var icon: String {
    switch self {
    case .branch: "arrow.triangle.branch"
    case .sequence: "arrow.left.arrow.right"
    case .architecture: "square.3.layers.3d"
    case .state: "arrow.triangle.2.circlepath"
    case .dataflow: "arrow.right.circle"
    case .calls: "list.bullet.indent"
    case .layers: "square.stack.3d.up"
    case .compare: "rectangle.split.2x1"
    case .model: "cylinder"
    case .impact: "scope"
    }
  }
}

struct DiagramCanvas: View {
  typealias Node = Artifact.Node
  typealias Edge = Artifact.Edge
  let item: Artifact
  var revision: ((String)->String?)? = nil
  let selected: String?
  let zoom: Double
  let choose: (Node) -> Void
  var nodes: [Node] { item.content.nodes }
  var edges: [Edge] { item.content.edges }
  var pattern: DiagramPattern? { DiagramPattern(rawValue: item.pattern ?? item.id) }
  var accent: Color { .indigo }
  var gap: CGFloat { 12 * zoom }
  func lookup(_ key: String) -> Node? { nodes.first { $0.id == key } }
  func outgoing(_ n: Node) -> [Edge] { edges.filter { $0.from == n.id } }
  func groups(_ ns: [Node]) -> [String] {
    ns.compactMap(\.group).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
  }
  func tile(_ n: Node, compact: Bool = false) -> some View {
    let active = selected == n.id
    let adjacent = edges.contains { ($0.from == selected && $0.to == n.id) || ($0.to == selected && $0.from == n.id) }
    let ink: Color = n.tone == "success" ? .green : n.tone == "error" ? .red : accent
    let shape = RoundedRectangle(cornerRadius: 13 * zoom, style: .continuous)
    let content = VStack(spacing: 4 * zoom) {
      HStack(spacing: 4) {
        if n.tone == "success" || n.tone == "error" {
          Image(systemName: n.tone == "success" ? "checkmark.circle" : "exclamationmark.circle")
            .foregroundStyle(ink)
        }
        Text(verbatim: n.label).fontWeight(.medium)
        if let path = n.file, let label = revision?(path) {
          Image(systemName: label == "変更あり" ? "exclamationmark.triangle.fill" : label == "参照不可" ? "square.dashed" : "questionmark.circle")
            .foregroundStyle(label == "変更あり" ? Color.orange : Color.secondary).help(label).accessibilityLabel(label)
        }
        if n.file != nil {
          Image(systemName: "arrow.up.right").font(.caption2).foregroundStyle(accent)
        }
      }
      if let subtitle = n.symbol ?? n.file.map({ ($0 as NSString).lastPathComponent }) {
        Text(verbatim: subtitle).font(.system(size: 11 * zoom, design: .monospaced))
          .foregroundStyle(.secondary)
      }
    }.multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
      .padding(8 * zoom).frame(maxWidth: .infinity, minHeight: (compact ? 44 : 62) * zoom)
    let tint = LinearGradient(
      colors: [Color.white.opacity(0.08), ink.opacity(active ? 0.14 : 0.03)],
      startPoint: .topLeading, endPoint: .bottomTrailing)
    return Button {
      choose(n)
    } label: {
      content.background(shape.fill(Color(nsColor: .controlBackgroundColor)))
        .shadow(color: .black.opacity(0.06), radius: 3, y: 2)
        .overlay(shape.fill(tint).allowsHitTesting(false))
        .overlay(
          shape.strokeBorder(
            active ? accent : adjacent ? accent.opacity(0.65) : Color.secondary.opacity(0.24), lineWidth: active || adjacent ? 1.6 : 0.7)
        )
        .overlay(alignment: .leading) {
          if active { Circle().fill(accent).frame(width: 8, height: 8).offset(x: -4) }
        }
        .contentShape(shape)
    }.buttonStyle(.plain).help(n.file ?? n.symbol ?? n.label)
  }
  func caption(_ title: String) -> some View {
    Text(verbatim: title).font(.system(size: 12 * zoom)).foregroundStyle(.secondary).fixedSize(
      horizontal: false, vertical: true)
  }
  func connector(_ label: String?, horizontal: Bool = false) -> some View {
    let layout =
      horizontal ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 6))
    return layout {
      if let label { caption(label) }
      Image(systemName: horizontal ? "arrow.right" : "arrow.down").foregroundStyle(accent)
    }.frame(maxWidth: horizontal ? 75 * zoom : nil)
  }
  func pathLabel(_ edge: Edge) -> String {
    let start = lookup(edge.from)?.label ?? edge.from
    let end = lookup(edge.to)?.label ?? edge.to
    return start + "  →  " + end + (edge.label.map { "  ·  " + $0 } ?? "")
  }
  func links(_ list: [Edge]) -> some View {
    ForEach(list.indices, id: \.self) { i in
      Button {
        if let target = lookup(list[i].to) { choose(target) }
      } label: {
        caption(pathLabel(list[i])).frame(maxWidth: .infinity, alignment: .leading)
      }.buttonStyle(.plain)
    }
  }
  func straight(_ ns: [Node]) -> Bool {
    ns.count > 1
      && zip(ns, ns.dropFirst()).allSatisfy { a, b in
        edges.contains { $0.from == a.id && $0.to == b.id }
      }
  }
  func flow(_ ns: [Node], horizontal: Bool = false) -> some View {
    let layout =
      horizontal ? AnyLayout(HStackLayout(spacing: 5)) : AnyLayout(VStackLayout(spacing: 6))
    return layout {
      ForEach(ns.indices, id: \.self) { i in
        if i > 0, let edge = edges.first(where: { $0.from == ns[i - 1].id && $0.to == ns[i].id }) {
          connector(edge.label, horizontal: horizontal)
        }
        tile(ns[i])
      }
    }
  }
  func fork(_ list: [Edge]) -> some View {
    VStack(spacing: 0) {
      Canvas { ctx, size in
        let w = size.width / CGFloat(max(1, list.count))
        var line = Path()
        line.move(to: CGPoint(x: size.width / 2, y: 0))
        line.addLine(to: CGPoint(x: size.width / 2, y: size.height / 2))
        line.move(to: CGPoint(x: w / 2, y: size.height / 2))
        line.addLine(to: CGPoint(x: size.width - w / 2, y: size.height / 2))
        for i in list.indices {
          let x = w * (CGFloat(i) + 0.5)
          line.move(to: CGPoint(x: x, y: size.height / 2))
          line.addLine(to: CGPoint(x: x, y: size.height))
        }
        ctx.stroke(line, with: .color(.secondary.opacity(0.6)), lineWidth: 1.25)
      }.frame(height: 32 * zoom)
      HStack(alignment: .top, spacing: gap) {
        ForEach(list.indices, id: \.self) { i in
          if let target = lookup(list[i].to) {
            VStack {
              caption(list[i].label ?? "↓")
              tile(target)
            }.frame(maxWidth: .infinity)
          }
        }
      }
    }
  }
  var tree: some View {
    var visited = Set<String>()
    var result = [(Node, Int, Edge?)]()
    func walk(_ n: Node, _ depth: Int, _ edge: Edge?) {
      guard visited.insert(n.id).inserted else { return }
      result.append((n, depth, edge))
      for e in outgoing(n) { if let child = lookup(e.to) { walk(child, depth + 1, e) } }
    }
    for n in nodes where !edges.contains(where: { $0.to == n.id }) { walk(n, 0, nil) }
    for n in nodes { walk(n, 0, nil) }
    return VStack(alignment: .leading, spacing: 7) {
      ForEach(result.indices, id: \.self) { i in
        let (n, d, e) = result[i]
        HStack {
          if d > 0 { Image(systemName: "arrow.turn.down.right").foregroundStyle(accent) }
          if let t = e?.label { caption(t).frame(maxWidth: 76 * zoom) }
          tile(n, compact: true)
        }.padding(.leading, CGFloat(min(5, max(0, d - 1))) * 18 * zoom)
      }
      links(
        edges.filter { edge in
          !result.contains {
            $0.2?.from == edge.from && $0.2?.to == edge.to && $0.2?.label == edge.label
          }
        })
    }
  }
  func columns(_ ns: [Node], boxed: Bool) -> some View {
    let keys = groups(ns)
    return HStack(alignment: .top, spacing: gap) {
      ForEach(keys, id: \.self) { key in
        let members = ns.filter { $0.group == key }
        VStack(spacing: gap) {
          caption(key)
          flow(members)
        }.padding(boxed ? 10 : 0).frame(maxWidth: .infinity)
          .overlay(
            RoundedRectangle(cornerRadius: 17).strokeBorder(
              .secondary.opacity(boxed ? 0.48 : 0), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
      }
    }
  }
  var lanes: some View {
    let actors = groups(nodes)
    return VStack(spacing: gap) {
      Grid(horizontalSpacing: 0, verticalSpacing: gap) {
        GridRow {
          ForEach(actors, id: \.self) { actor in Text(actor).bold().frame(maxWidth: .infinity) }
        }
        ForEach(edges.indices, id: \.self) { i in
          let e = edges[i]
          if let a = lookup(e.from), let b = lookup(e.to),
            let x = actors.firstIndex(of: a.group ?? ""),
            let y = actors.firstIndex(of: b.group ?? "")
          {
            GridRow {
              ForEach(0..<min(x, y), id: \.self) { _ in Color.clear.frame(height: 1) }
              Button {
                choose(b)
              } label: {
                VStack(spacing: 3) {
                  caption(String(i + 1) + " · " + (e.label ?? b.label))
                  HStack(spacing: 0) {
                    if x >= y { Image(systemName: "arrowtriangle.left.fill").font(.caption2) }
                    Rectangle().frame(height: 1)
                    if x < y { Image(systemName: "arrowtriangle.right.fill").font(.caption2) }
                  }.foregroundStyle(accent).padding(.horizontal, 14)
                }.frame(maxWidth: .infinity, minHeight: 46)
                  .background(
                    accent.opacity(selected == b.id ? 0.16 : 0.06),
                    in: RoundedRectangle(cornerRadius: 10))
              }.buttonStyle(.plain).gridCellColumns(abs(x - y) + 1)
              ForEach((max(x, y) + 1)..<actors.count, id: \.self) { _ in
                Color.clear.frame(height: 1)
              }
            }
          }
        }
      }.background {
        HStack(spacing: 0) {
          ForEach(actors, id: \.self) { _ in
            Rectangle().fill(.secondary.opacity(0.2)).frame(width: 1).frame(maxWidth: .infinity)
          }
        }
      }
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 105 * zoom))]) {
        ForEach(nodes) { n in tile(n, compact: true) }
      }
    }
  }
  @ViewBuilder var layout: some View {
    switch pattern {
    case .branch:
      if let n = nodes.first(where: { outgoing($0).count >= 2 }),
        let i = nodes.firstIndex(where: { $0.id == n.id }), outgoing(n).count <= 3,
        Set(nodes.dropFirst(i + 1).map(\.id)) == Set(outgoing(n).map(\.to)),
        edges.count == i + outgoing(n).count,
        i == 0 || straight(Array(nodes.prefix(i + 1)))
      {
        VStack(spacing: 0) {
          flow(Array(nodes.prefix(i + 1))).frame(maxWidth: 240 * zoom)
          fork(outgoing(n))
        }
      } else {
        tree
      }
    case .sequence:
      if (2...4).contains(groups(nodes).count), nodes.allSatisfy({ $0.group != nil }) {
        lanes
      } else {
        tree
      }
    case .architecture, .compare, .impact:
      let ns = pattern == .impact ? Array(nodes.dropFirst()) : nodes
      if (2...3).contains(groups(ns).count), ns.allSatisfy({ $0.group != nil }) {
        if pattern == .impact, let first = nodes.first {
          tile(first).frame(maxWidth: 220 * zoom)
          connector(nil)
        }
        columns(ns, boxed: pattern == .architecture)
        links(
          edges.filter { e in
            guard let i = ns.firstIndex(where: { $0.id == e.from }),
              let j = ns.firstIndex(where: { $0.id == e.to })
            else { return true }
            return ns[i].group != ns[j].group || j != i + 1
          })
      } else {
        tree
      }
    case .state:
      LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: gap) {
        ForEach(nodes) { n in
          VStack(alignment: .leading) {
            tile(n)
            links(outgoing(n))
          }
        }
      }
    case .dataflow:
      if straight(nodes), edges.count == nodes.count - 1 {
        ForEach(Array(stride(from: 0, to: nodes.count, by: 2)), id: \.self) { i in
          if i > 0 { connector(outgoing(nodes[i - 1]).first?.label) }
          flow(Array(nodes[i..<min(i + 2, nodes.count)]), horizontal: true)
        }
      } else {
        tree
      }
    case .layers:
      ForEach(nodes) { n in
        HStack {
          caption(n.group ?? "層").frame(width: 76 * zoom)
          tile(n, compact: true)
        }
        .padding(8).background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
        links(outgoing(n))
      }
    case .model:
      if nodes.count <= 3, straight(nodes), edges.count == nodes.count - 1 {
        ViewThatFits(in: .horizontal) {
          flow(nodes, horizontal: true).frame(minWidth: 475 * zoom)
          flow(nodes)
        }
      } else {
        tree
      }
    case .calls: tree
    case nil:
      ForEach(nodes) { n in
        tile(n)
        links(outgoing(n))
      }
    }
  }
  var body: some View {
    VStack(spacing: gap) { layout }.padding(18).frame(maxWidth: .infinity, minHeight: 270)
      .font(.system(size: 14 * zoom))
      .background {
        Canvas { ctx, size in
          for y in stride(from: 7.0, to: size.height, by: 15) {
            for x in stride(from: 7.0, to: size.width, by: 15) {
              ctx.fill(
                Path(ellipseIn: CGRect(x: x, y: y, width: 1.5, height: 1.5)),
                with: .color(.secondary.opacity(0.24)))
            }
          }
        }.background(Color(nsColor: .windowBackgroundColor)).clipShape(
          RoundedRectangle(cornerRadius: 16))
      }
  }
}
