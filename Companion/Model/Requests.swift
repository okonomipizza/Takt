import SwiftUI

extension Model {
  func invalidateRequests() {
    for lane in Array(requests.keys) { cancelRequest(lane) }
  }

  func cancelRequest(_ lane: String = "document") {
    guard let id = requests.removeValue(forKey: lane) else { return }
    if lane == "document" { loadingDelay?.cancel(); loadingPath = nil }
    if features.contains("cancel") {
      send(["action":"cancel","args":["lane":lane, "requestID":id]])
    }
  }

  func request(_ action: String, _ args: Dict, continuing: String? = nil) {
    let path = args["path"] as? String ?? ""
    let lane = action == "search" ? "search" : action == "observe" ? "observe" : action == "list" ? "tree:"+path : args["snippetID"] != nil ? "snippet" : "document"
    let id = continuing ?? UUID().uuidString
    requests[lane] = id
    if lane == "document" {
      loadingPath = nil
      loadingDelay?.cancel()
      loadingDelay = Task { [weak self] in
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled, self?.requests[lane] == id else { return }
        self?.loadingPath = path
      }
    }
    var tagged = args
    if action == "show_diff", tagged["ignore"] == nil { tagged["ignore"] = ignoreSpaces }
    tagged["lane"] = lane
    tagged["requestID"] = id
    send(["thread": thread.isEmpty ? "local-browser" : thread, "action": action, "args": tagged])
  }

  func consume(_ p: Packet) -> Bool {
    guard p.ack == nil else { return true }
    guard let id = p.args?.requestID else { return p.args?.lane == nil }
    guard let lane = p.args?.lane, requests[lane] == id else { return false }
    requests.removeValue(forKey: lane)
    if lane == "document" { loadingDelay?.cancel(); loadingPath = nil }
    return true
  }
}
