import AppKit
import SwiftUI

// Standalone fixture links only SourceReader and Patch, without app settings.
extension Color {
    static let mintInk = Color.mint
    static let roseInk = Color.pink
}
@main struct ViewerTest {
    struct Event: Decodable {
        let body: String
        let thread: String
        let line: Int
    }
    @MainActor static func editor(in view: NSView) -> NSTextView? {
        if let text = view as? NSTextView { return text }
        for child in view.subviews {
            if let result = editor(in: child) { return result }
        }
        return nil
    }
    @MainActor static func main() throws {
        _ = NSApplication.shared
        var saved = [String: NSRange]()
        let frame = NSRect(x: 0, y: 0, width: 540, height: 175)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        for step in 0..<3 {
            guard let input = readLine() else { return }
            let event = try JSONDecoder().decode(Event.self, from: Data(input.utf8))
            let text = event.body
            let prior = saved[event.thread]
            precondition((prior != nil) == (step == 2))
            let range = prior ?? LineIndex(text).selection(event.line-1,event.line-1)!
            let reader = SourceReader(text:text,diff:false,size:14,accent:.indigo,
                                      selection:.constant(TextSelection(range:Range(range,in:text)!)))
            let host = NSHostingView(rootView:reader)
            host.frame = frame
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.08))
            let view = editor(in:host)!
            precondition(view.string == text && view.selectedRange() == range)
            if let scroll = view.enclosingScrollView, let layout = view.layoutManager,
               let container = view.textContainer {
                layout.ensureLayout(for:container)
                let clip = scroll.contentView
                var end = clip.bounds
                end.origin.x = view.frame.maxX
                let limit = clip.constrainBoundsRect(end)
                precondition(limit.maxX >= view.textContainerOrigin.x + layout.usedRect(for:container).maxX)
            }
            let bitmap = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
            host.cacheDisplay(in:host.bounds,to:bitmap)
            precondition(bitmap.pixelsWide > 0)
            if step < 2 {
                let token = step == 0 ? "Next" : "Skip"
                view.setSelectedRange((text as NSString).range(of:token))
                saved[event.thread] = view.selectedRange()
            } else {
                precondition((text as NSString).substring(with:view.selectedRange()) == "Next")
            }
            FileHandle.standardOutput.write(Data("rendered\n".utf8))
        }
    }
}
