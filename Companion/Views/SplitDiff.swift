import SwiftUI

extension Reader {
  func cell(_ line: PatchRow.Line?, _ sign: String, _ color: Color) -> some View {
    Text(line.map { "\($0.number)  " + sign + " " + $0.text } ?? " ").font(
      .system(.body, design: .monospaced)
    ).textSelection(.enabled).padding(4).frame(maxWidth: .infinity, alignment: .leading).background(
      color.opacity(0.15))
  }
  var split: some View {
    let rows = PatchRow.parse(m.reading.text)
    return VStack {
      HStack {
        Text("変更前 · HEAD")
        Spacer()
        Text("変更後 · 作業ツリー")
      }
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(rows.indices, id: \.self) { i in
            let row = rows[i]
            if let h = row.header {
              Text(h).foregroundStyle(.secondary)
            } else {
              HStack(alignment: .top, spacing: 1) {
                cell(row.left, row.changed ? "−" : " ", row.changed ? .red : .clear)
                cell(row.right, row.changed ? "+" : " ", row.changed ? .green : .clear)
              }
            }
          }
        }
      }
    }
  }
}
