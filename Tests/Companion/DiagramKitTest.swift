import SwiftUI

typealias LocalState<T> = SwiftUI.State<T>
@main struct DiagramKitTest {
  @MainActor static func main() throws {
    _ = NSApplication.shared
    let data = try Data(
      contentsOf: URL(fileURLWithPath: "Skills/takt-diagrams/references/examples.json"))
    let samples = try JSONSerialization.jsonObject(with: data) as! [[String: Any]]
    precondition(samples.count == 10)
    for (i, raw) in samples.enumerated() {
      let encoded = try JSONSerialization.data(withJSONObject: raw)
      let a = Artifact.decode(String(decoding: encoded, as: UTF8.self))!
      precondition(a.pattern == DiagramPattern.allCases[i].rawValue)
      for width in [360, 540, 900] {
        let canvas = DiagramCanvas(item: a, selected: a.content.nodes.first?.id, zoom: 1) { _ in }
        let view = canvas.frame(width: CGFloat(width)).fixedSize(horizontal: false, vertical: true)
          .environment(\.colorScheme, width == 360 ? .dark : .light)
        let render = ImageRenderer(content: view)
        let image = render.nsImage!
        precondition(image.size.height >= 260 && image.size.width == CGFloat(width))
        if CommandLine.arguments.count > 1 {
          let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
          try rep.representation(using: .png, properties: [:])!.write(
            to: URL(fileURLWithPath: CommandLine.arguments[1] + "/" + a.id + String(width) + ".png")
          )
        }
      }
      print("PASS", a.id)
    }
  }
}
