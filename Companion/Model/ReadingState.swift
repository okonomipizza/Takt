import SwiftUI

enum ReaderTab: Int, Codable, CaseIterable {
  case diagram = 0, code = 1, diff = 2

  var title: String {
    switch self {
    case .diagram: "図解"
    case .code: "コード"
    case .diff: "Diff"
    }
  }
}

struct ReadingState {
  var path = ""
  var text = ""
  var version = ""
  var tab: ReaderTab = .code
  var share = false
  var wide = false
  var selection: TextSelection?
  var offset = CGPoint.zero
  var diffHead:String?
  var diffFocus = 0
  let identity = UUID()
}

struct Snippet {
  let path: String
  let start: Int
  let end: Int
  let text: String
}
