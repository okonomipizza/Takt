import AppKit
import SwiftUI

extension Color {
  static let mintInk = Color.mint
  static let roseInk = Color.pink
}

@main struct SyntaxBench {
  @MainActor static func main() async {
    for (name, lines, label) in [("small",100,"line"), ("large",14000,"line"), ("unicode",2000,"日本語")] {
      let source = (0..<lines).map { "func run\($0)() { let message = \"\(label)\"; print(message) } // comment\n" }.joined()
      var plain = [Double](), painted = [Double](), stalls = [Double]()
      for n in 0..<20 {
        let start = Date()
        let out = NSMutableAttributedString(string:source)
        plain.append(-start.timeIntervalSinceNow*1000)
        let syntax = await InkStore().read(source,ext:"swift",key:name)
        let paint = Date()
        TreeInk.paint(out,syntax,dark:n%2 == 0)
        stalls.append(-paint.timeIntervalSinceNow*1000)
        painted.append(-start.timeIntervalSinceNow*1000)
      }
      print("p95",name,"plain",plain.sorted()[18],"first color",painted.sorted()[18],"blocking paint",stalls.sorted()[18])
      let store = InkStore()
      let cold = Date()
      let result = await store.read(source,ext:"swift",key:name)
      precondition(result.rows.first?.label.contains("run0") == true)
      print("cold",name,-cold.timeIntervalSinceNow*1000)
      var hits = [Double]()
      var samples = [Double]()
      for n in 0..<20 {
        let start = Date()
        let value = await store.read(source,ext:"swift",key:name)
        hits.append(-start.timeIntervalSinceNow*1000)
        let t = Date()
        autoreleasepool {
          let output = NSMutableAttributedString(string:source)
          TreeInk.paint(output,value,dark:n%2 == 0)
        }
        samples.append(-t.timeIntervalSinceNow*1000)
      }
      let parses = await store.parses
      precondition(parses == 1)
      print("hit p95",hits.sorted()[18])
      samples.sort()
      print(name, source.utf8.count, samples[9], samples[18])
    }
  }
}
