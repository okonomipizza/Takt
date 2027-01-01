import SwiftUI

@main struct TaktReader: App {
  let model: Model
  init() {
    model = Model()
    model.start()
    SSHConnections.shared.maintain(model.savedMachines)
  }
  var body: some Scene { WindowGroup("Takt") { Reader(m: model) } }
}
