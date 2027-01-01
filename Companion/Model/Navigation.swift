import SwiftUI

struct Visit: Codable, Equatable {
  let path, version: String
  let tab: ReaderTab
  let start, length: Int?
  let offset: CGPoint
  let diagram: UUID?
  let camera: CompanionDiagrams.Camera?
  var diffFocus:Int?
  var diffHead:String?
}

struct Trail: Codable {
  var back: [Visit] = []
  var forward: [Visit] = []
  var resume: Visit?

  mutating func push(_ from: Visit, forward direction: Bool? = nil) {
    if direction == true {
      forward.removeLast()
    } else if direction == false {
      back.removeLast()
      forward.append(from)
      if forward.count > 50 { forward.removeFirst() }
      return
    } else {
      forward.removeAll()
    }
    back.append(from)
    if back.count > 50 { back.removeFirst() }
  }
}

extension Model {
  var visit: Visit {
    var span: NSRange?
    if case .selection(let selected) = reading.selection?.indices {
      span = NSRange(selected, in: reading.text)
    }
    let diagram = reading.tab == .diagram
    return Visit(path:reading.path, version:reading.version, tab:reading.tab,
                 start:span?.location, length:span?.length, offset:reading.offset,
                 diagram:diagram ? current : nil, camera:diagram ? camera : nil,diffFocus:reading.diffFocus,diffHead:reading.diffHead)
  }

  func navigate(forward: Bool) {
    interacted()
    guard let target = forward ? trail.forward.last : trail.back.last else { return }
    do {
      let from = visit
      if let diagram = target.diagram {
        try saveBeforeLeaving()
        try load(diagram)
        cancelRequest()
        reading.tab = .diagram
        reading.share = false
        reading.wide = false
        if let saved = target.camera { camera = saved }
        trail.push(from, forward:forward)
        save()
      } else {
        requestVisit(target, forward:forward)
      }
    } catch { status = error.localizedDescription }
  }

  func requestVisit(_ target: Visit, forward: Bool? = nil) {
    guard !target.path.isEmpty else { return }
    let id = UUID().uuidString
    request(target.tab == .diff ? "show_diff" : "show_code", ["path":target.path], continuing:id)
    travel = (id,target,forward)
  }

  func switchTab(_ tab: ReaderTab) {
    interacted()
    guard reading.tab != tab, save() else { return }
    if tab == .diagram || reading.path.isEmpty {
      cancelRequest()
      if !reading.path.isEmpty && current != nil { trail.push(visit) }
      reading.tab = tab
      reading.wide = false
      reading.share = false
      save()
    } else {
      request(tab == .code ? "show_code" : "show_diff", ["path": reading.path])
    }
  }

  func display(_ next: ReadingState, requestID: String?, record: Bool) {
    let from = visit
    symbols = []
    manualSelection = false
    var state = next
    if let trip = travel, trip.id == requestID {
      travel = nil
      if trip.target.version == state.version && trip.target.diffHead == state.diffHead {
        state.diffFocus = trip.target.diffFocus ?? 0
        state.offset = trip.target.offset
        state.selection = nil
        if let start = trip.target.start, let length = trip.target.length,
           start >= 0, length >= 0, start <= state.text.utf16.count,
           length <= state.text.utf16.count - start,
           let r = Range(NSRange(location:start,length:length), in:state.text) {
          state.selection = TextSelection(range:r)
        }
      } else {
        state.diffFocus = 0
        state.selection = nil
        navigationNotice = "ファイルが変更されたため、以前の選択を解除しました"
      }
      if let direction = trip.forward { trail.push(from, forward:direction) }
    } else if record && (from.diagram != nil || !from.path.isEmpty) {
      let before = reading
      reading = state
      if before.tab != state.tab || from.path != state.path ||
          from.start != visit.start || from.length != visit.length { trail.push(from) }
      return
    }
    reading = state
  }

  func readTrail() throws {
    guard let db else { return }
    try db.run("CREATE TABLE IF NOT EXISTS reader_trails(scope TEXT PRIMARY KEY, payload TEXT NOT NULL)")
    guard let raw = try db.run("SELECT payload FROM reader_trails WHERE scope=?", [scope]).first?.first else { return }
    trail = try JSONDecoder().decode(Trail.self,from:Data(raw.utf8))
  }
}
