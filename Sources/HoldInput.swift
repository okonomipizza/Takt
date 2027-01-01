import AppKit
import SwiftUI

// App-local events only. A sheet must own the key window to handle its own recording.
struct HoldInput:NSViewRepresentable {
    @AppStorage(HoldKey.preference) private var configured = 0
    @AppStorage(HoldKey.togglePreference) private var toggle = false
    let active:Bool
    let ready:Bool
    let start:()->Void
    let finish:()->Void
    let cancel:()->Void

    var conversation = false
    var prime:(()->Void)?
    var discard:(()->Void)?
    var enter:(()->Bool)? = nil

    final class Receiver:NSView {
        var owner:HoldInput?
        private var monitor:Any?
        private var state = HoldKey()
        private var command = CommandHold.idle
        private var delay:Task<Void,Never>?
        private var limit:Task<Void,Never>?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window else {return}
            NotificationCenter.default.addObserver(self,selector:#selector(interrupt),name:NSWindow.didResignKeyNotification,object:window)
            NotificationCenter.default.addObserver(self,selector:#selector(interrupt),name:NSApplication.willResignActiveNotification,object:nil)
            monitor = NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.keyUp,.flagsChanged]) { [weak self] event in
                guard let self,let owner = self.owner,let window = self.window,window.isKeyWindow,
                      event.window === window || (event.type == .flagsChanged && event.window == nil),
                      window.attachedSheet == nil,NSApp.isActive else {return event}
                let mods = event.modifierFlags.intersection([.control,.command,.option,.shift,.function])
                let marked = (window.firstResponder as? NSTextInputClient)?.hasMarkedText() == true
                if owner.conversation && self.command != .idle && event.type != .keyUp {
                    let released = event.type == .flagsChanged && event.keyCode == CommandHold.right && !mods.contains(.command)
                    self.delay?.cancel()
                    if self.command.reset() {
                        if released {owner.finish()} else {owner.cancel()}
                    } else {owner.discard?()}
                    return event
                }
                if event.type == .flagsChanged {
                    if owner.conversation,owner.ready,!marked,self.state.pressed == nil,
                       self.command.press(key:event.keyCode,alone:mods == .command) {
                        owner.prime?()
                        self.delay = Task { @MainActor [weak self] in
                            do {try await Task.sleep(for:CommandHold.delay)} catch {return}
                            guard let self,!Task.isCancelled,let owner = self.owner else {return}
                            let ready = owner.conversation && owner.ready && NSApp.isActive &&
                                self.window?.isKeyWindow == true && self.window?.attachedSheet == nil &&
                                NSEvent.modifierFlags.contains(.command)
                            if self.command.elapsed(ready:ready) {owner.start()} else {owner.discard?()}
                        }
                    }
                    return event
                }
                let plain = mods.subtracting(.function).isEmpty
                if event.type == .keyDown,plain,!marked,[36,76].contains(event.keyCode),
                   let enter = owner.enter,!event.isARepeat,enter() {return nil}
                let action = self.state.event(key:event.keyCode,down:event.type == .keyDown,
                                              repeated:event.isARepeat,configured:owner.configured,ready:owner.ready,toggle:!owner.conversation && owner.toggle,plain:plain)
                switch action {
                case .pass:return event
                case .start:
                    owner.start()
                    self.limit = Task { [weak self] in
                        do {try await Task.sleep(for:.seconds(120))} catch {return}
                        self?.interrupt()
                    }
                case .finish:
                    self.limit?.cancel()
                    owner.finish()
                case .consume,.cancel:break
                }
                return nil
            }
        }
        @objc private func interrupt() {
            limit?.cancel()
            delay?.cancel()
            if command == .waiting {owner?.discard?()}
            if command.reset() {owner?.cancel()}
            if state.interrupt() == .cancel {owner?.cancel()}
        }
        func update(_ next:HoldInput) {
            if owner?.active == true && !next.active {
                limit?.cancel()
                _ = command.reset()
                _ = state.interrupt()
            }
            owner = next
        }
        func stop() {
            interrupt()
            if let monitor {NSEvent.removeMonitor(monitor)}
            monitor = nil
            NotificationCenter.default.removeObserver(self)
        }
    }
    func makeNSView(context:Context)->Receiver {
        let receiver = Receiver()
        receiver.owner = self
        return receiver
    }
    func updateNSView(_ receiver:Receiver,context:Context) {receiver.update(self)}
    static func dismantleNSView(_ receiver:Receiver,coordinator:()) {
        receiver.stop()
        receiver.owner = nil
    }
}
