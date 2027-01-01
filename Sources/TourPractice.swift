import SwiftUI
import AppKit

struct TourMapping:Identifiable {
    let id,shortcut,action:String
    let key:String
    let modifiers:NSEvent.ModifierFlags
    let function:UInt16?
    init(_ label:String,_ shortcut:String,_ action:String,_ key:String,_ modifiers:NSEvent.ModifierFlags,_ function:UInt16? = nil) {
        id = label
        self.shortcut = shortcut
        self.action = action
        self.key = key
        self.modifiers = modifiers
        self.function = function
    }
    static func rows(_ hold:Int,_ toggle:Bool) -> [Self] {
        let top:Self
        if let code = HoldKey.keys[hold] {
            top = Self("Top","F"+String(hold),"押している間だけ録音","",[],code)
        } else {top = Self("Top","右⌘","200 ms 長押しで開始","",[.command],CommandHold.right)}
        return [top,
            Self("Side ＋ Top","⇧⌘K","Takt 操作の入力欄へ移動","k",[.shift,.command]),
            Self("Tall ＋ Top","⇧⌘B","最後の発言から分岐","b",[.shift,.command]),
            Self("Short ＋ Top","⇧⌘Return","追加指示を確認","\r",[.shift,.command]),
            Self("C1","⌃⌘E","選択を固定","e",[.control,.command]),
            Self("Side ＋ C1","⇧⌘E","一時的に引用","e",[.shift,.command]),
            Self("Tall ＋ C1","⌘Return","送信確認・メモ保存","\r",.command),
            Self("Short ＋ C1","⌃⌘Return","確認した内容を送信","\r",[.control,.command]),
            Self("C2","Esc","録音取消・応答中断","\u{1b}",[])]
    }
    func matches(_ event:NSEvent)->Bool {
        if function == CommandHold.right {
            return event.type == .flagsChanged && event.keyCode == CommandHold.right && event.modifierFlags.contains(.command)
        }
        guard event.type == .keyDown,!event.isARepeat,
              event.modifierFlags.intersection([.command,.control,.shift,.option]) == modifiers else {return false}
        if let function {return event.keyCode == function}
        return event.charactersIgnoringModifiers?.lowercased() == key
    }
}

struct TourMappingGrid:View {
    let rows:[TourMapping]
    var checked:Set<String>? = nil
    var body:some View {
        Grid(alignment:.leading,horizontalSpacing:12,verticalSpacing:9) {
            ForEach(rows){row in
                GridRow {
                    if let checked {
                        let done = checked.contains(row.id)
                        Image(systemName:done ? "checkmark.circle.fill":"circle")
                            .foregroundStyle(done ? Color.accentColor:Color.secondary)
                            .accessibilityLabel(done ? "確認済み":"未確認")
                    }
                    Text(row.id).foregroundStyle(.secondary)
                    Text(row.shortcut).monospaced()
                    Text(row.action)
                }
            }
        }.font(.callout)
    }
}

struct TourPractice:View {
    let hold:Int
    let toggle:Bool
    #if APP_RESTART_TEST
    var observed:((String?)->Void)? = nil
    #endif
    @Environment(\.dismiss) private var dismiss
    @LocalState private var checked:Set<String> = []
    @LocalState private var last = ""
    var body:some View {
        let rows = TourMapping.rows(hold,toggle)
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("TourBox の割り当て").font(.headline)
                Spacer()
                Text("\(checked.count) / \(rows.count)").monospacedDigit()
            }
            Text("受け取ったキーだけを確認します。録音や送信は行いません。Esc は C2 のテストに使います。").foregroundStyle(.secondary)
            TourMappingGrid(rows:rows,checked:checked)
            Text(last.isEmpty ? "ボタンを押してください":last).foregroundStyle(Color.accentColor)
            HStack {
                Button("やり直す"){checked = [];last = ""}
                Spacer()
                Button("閉じる"){dismiss()}.keyboardShortcut("w",modifiers:.command)
            }
        }.padding(22).frame(width:470).background {
            TourPracticeInput(rows:rows){ row in
                #if APP_RESTART_TEST
                observed?(row?.id)
                #endif
                if let row {checked.insert(row.id);last = row.id+" · "+row.action}
                else {last = "一覧にないキーです。割り当てを確認してください。"}
            }
        }
    }
}

private struct TourPracticeInput:NSViewRepresentable {
    let rows:[TourMapping]
    let report:(TourMapping?)->Void
    final class Receiver:NSView {
        var owner:TourPracticeInput?
        var monitor:Any?
        func stop() {
            if let monitor {NSEvent.removeMonitor(monitor)}
            monitor = nil
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else {return}
            monitor = NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.flagsChanged]){[weak self] event in
                guard let self,let owner,let window,window.isKeyWindow,window.attachedSheet == nil,
                      event.window === window,NSApp.isActive else {return event}
                if event.type == .flagsChanged {
                    if let row = owner.rows.first(where:{$0.matches(event)}) {owner.report(row)}
                    return event
                }
                if event.isARepeat {return nil}
                if let row = owner.rows.first(where:{$0.matches(event)}) {
                    owner.report(row)
                    return nil
                }
                if event.modifierFlags.contains(.command) && ["w","q","h"].contains(event.charactersIgnoringModifiers ?? "") {return event}
                if [48,49,36].contains(event.keyCode) && event.modifierFlags.intersection([.control,.option,.command]).isEmpty {return event}
                owner.report(nil)
                return nil
            }
        }
    }
    func makeNSView(context:Context)->Receiver {Receiver()}
    func updateNSView(_ view:Receiver,context:Context){view.owner = self}
    static func dismantleNSView(_ view:Receiver,coordinator:()){view.stop();view.owner = nil}
}
