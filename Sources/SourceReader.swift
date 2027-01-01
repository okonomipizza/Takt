import SwiftUI
import AppKit

// Keep the original string intact so selection offsets are valid even with Japanese text.
struct SourceReader: NSViewRepresentable {
    let text: String
    let diff: Bool
    let size: Double
    let accent: Color
    @Binding var selection: TextSelection?

    var offset:Binding<CGPoint>? = nil
    var prose = false
    var go = false

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: SourceReader
        var signature = ""
        var replacing = false
        init(_ view: SourceReader) { parent = view }
        @objc func scrolled(_ notification:Notification) {
            guard let scroll = notification.object as? NSScrollView else {return}
            let origin = scroll.contentView.bounds.origin
            parent.offset?.wrappedValue = CGPoint(x:max(0,origin.x),y:max(0,origin.y))
        }
        func textViewDidChangeSelection(_ notification: Notification) {
            guard !replacing, let editor = notification.object as? NSTextView,
                  let range = Range(editor.selectedRange(),in:parent.text) else { return }
            editor.enclosingScrollView?.verticalRulerView?.needsDisplay = true
            parent.selection = range.isEmpty ? nil : TextSelection(range:range)
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let editor = scroll.documentView as! NSTextView
        if offset != nil {
            NotificationCenter.default.addObserver(context.coordinator,selector:#selector(Coordinator.scrolled(_:)),name:NSScrollView.didEndLiveScrollNotification,object:scroll)
        }
        scroll.borderType = .noBorder
        scroll.clipsToBounds = true
        scroll.contentView.clipsToBounds = true
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor
        editor.drawsBackground = false
        editor.isEditable = false
        editor.isSelectable = true
        editor.isAutomaticLinkDetectionEnabled = false
        editor.textContainerInset = NSSize(width:3,height:7)
        editor.delegate = context.coordinator
        editor.isHorizontallyResizable = !prose
        scroll.hasHorizontalScroller = !prose
        editor.textContainer?.widthTracksTextView = prose
        if !prose {
            editor.maxSize = NSSize(width:1e7,height:1e7)
            editor.textContainer?.containerSize = editor.maxSize
        }
        let ruler = LineRuler(scrollView:scroll,orientation:.verticalRuler)
        ruler.clipsToBounds = true
        ruler.clientView = editor
        ruler.toolTip = "クリックで行を選択 · Shift＋クリックで範囲選択"
        scroll.verticalRulerView = ruler
        scroll.hasVerticalRuler = true
        scroll.hasHorizontalRuler = false
        scroll.rulersVisible = true
        return scroll
    }
    // Use a UTF-16 position rather than a glyph index, which can change with the font.
    struct ReadingPosition {
        let character:Int
        let displacement:CGFloat
        let x:CGFloat
        @MainActor init?(_ editor:NSTextView) {
            guard let layout = editor.layoutManager,let container = editor.textContainer else {return nil}
            let visible = editor.visibleRect
            let origin = editor.textContainerOrigin
            let glyphs = layout.glyphRange(forBoundingRect:visible.offsetBy(dx:-origin.x,dy:-origin.y),in:container)
            guard glyphs.length > 0 else {return nil}
            character = layout.characterIndexForGlyph(at:glyphs.location)
            displacement = visible.minY - origin.y - layout.lineFragmentRect(forGlyphAt:glyphs.location,effectiveRange:nil).minY
            x = visible.minX
        }
        @MainActor func restore(_ editor:NSTextView,in scroll:NSScrollView) {
            guard let layout = editor.layoutManager,let container = editor.textContainer,
                  character < (editor.textStorage?.length ?? 0) else {return}
            layout.ensureLayout(for:container)
            scroll.layoutSubtreeIfNeeded()
            let glyph = layout.glyphIndexForCharacter(at:character)
            let line = layout.lineFragmentRect(forGlyphAt:glyph,effectiveRange:nil)
            let y = line.minY + editor.textContainerOrigin.y + min(displacement,line.height - 1)
            scroll.contentView.scroll(to:CGPoint(x:x,y:max(0,y)))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let editor = scroll.documentView as! NSTextView
        let coordinator = context.coordinator
        let dark = context.environment.colorScheme == .dark
        let key = "\(go):\(size):\(accent):\(dark):\(diff)"
        let changed = text != coordinator.parent.text
        coordinator.parent = self
        func reveal() -> Bool {
            guard case .selection(let selected) = selection?.indices else {return false}
            let range = NSRange(selected,in:text)
            if range != editor.selectedRange() {
                coordinator.replacing = true
                editor.setSelectedRange(range)
                editor.scrollRangeToVisible(range)
                coordinator.replacing = false
            }
            return true
        }
        if !changed && key == coordinator.signature {
            if reveal() {return}
            if selection == nil && editor.selectedRange().length != 0 {
                coordinator.replacing = true
                editor.setSelectedRange(NSRange(location:0,length:0))
                coordinator.replacing = false
            }
            return
        }
        let initial = coordinator.signature.isEmpty
        coordinator.signature = key
        coordinator.replacing = true
        defer {coordinator.replacing = false}
        let position = !initial && !changed ? ReadingPosition(editor):nil
        let old = editor.selectedRange()
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 5
        let output = NSMutableAttributedString(string:text,attributes:[
            .font:prose ? NSFont.systemFont(ofSize:size):NSFont.monospacedSystemFont(ofSize:size,weight:.regular),
            .foregroundColor:NSColor.labelColor,.paragraphStyle:style])
        let whole = NSRange(location:0,length:output.length)
        let ink = NSColor(accent)
        if diff, let lines = try? NSRegularExpression(pattern:"(?m)^[+-].*$") {
            lines.enumerateMatches(in:text,range:whole) { result,_,_ in
                guard let r = result?.range else {return}
                let positive = (text as NSString).character(at:r.location) == 43
                let color:NSColor = positive ? (dark ? NSColor(Color.mintInk) : .systemGreen) : (dark ? NSColor(Color.roseInk) : .systemRed)
                output.addAttributes([.foregroundColor:color,.backgroundColor:color.withAlphaComponent(0.12)],range:r)
            }
        }
        if go && !diff { GoInk.apply(output,dark:dark) } else if !prose,let keywords = try? NSRegularExpression(pattern:#"\b(class|let|var|func|async|case|guard|return|struct|if|else|enum|throw|try|import|final|private|public|await|throws|for|switch|protocol|actor)\b"#) {
            keywords.enumerateMatches(in:text,range:whole) { m,_,_ in
                if let m { output.addAttribute(.foregroundColor,value:ink,range:m.range) }
            }
        }
        if let ruler = scroll.verticalRulerView as? LineRuler {
            if changed || ruler.index.starts.isEmpty {
                ruler.index = LineIndex(text)
                ruler.anchor = nil
            }
            ruler.fontSize = max(9,size-2)
            ruler.ink = ink
            let digits = max(2, String(ruler.index.starts.count).count)
            let sample = String(repeating: "8", count: digits) as NSString
            ruler.ruleThickness = ceil(sample.size(withAttributes: [.font:ruler.numberFont]).width) + 14
            ruler.needsDisplay = true
            editor.textContainerInset = NSSize(width:prose ? 6 : 4,height:7)
            ruler.needsDisplay = true
        }
        editor.textStorage?.setAttributedString(output)
        if initial,let origin = offset?.wrappedValue,origin != .zero {
            DispatchQueue.main.async { [weak scroll] in
                guard let scroll else {return}
                scroll.layoutSubtreeIfNeeded()
                scroll.contentView.scroll(to:origin)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
        if let position {
            if case .selection(let selected) = selection?.indices {
                editor.setSelectedRange(NSRange(selected,in:text))
            } else {editor.setSelectedRange(NSRange(location:0,length:0))}
            position.restore(editor,in:scroll)
            return
        }
        if reveal() {return}
        if !changed && selection != nil {editor.setSelectedRange(old)}
        else { editor.setSelectedRange(NSRange(location:0,length:0)); editor.scrollToBeginningOfDocument(nil) }
    }
}

private final class LineRuler:NSRulerView {
    var index = LineIndex("")
    var anchor:Int?
    var fontSize:CGFloat = 12
    var ink:NSColor = .controlAccentColor
    private var hits:[(CGRect,Int)] = []

    var numberFont: NSFont { .monospacedDigitSystemFont(ofSize:fontSize,weight:.regular) }
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: bounds).addClip()
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        let pixel = 1 / (window?.backingScaleFactor ?? 2)
        NSColor.separatorColor.withAlphaComponent(0.25).setFill()
        NSRect(x:bounds.maxX-pixel,y:bounds.minY,width:pixel,height:bounds.height).fill()
        drawHashMarksAndLabels(in: dirtyRect)
    }
    override func drawHashMarksAndLabels(in rect:NSRect) {
        hits.removeAll(keepingCapacity:true)
        guard let editor = clientView as? NSTextView,let layout = editor.layoutManager,
              let container = editor.textContainer,!index.starts.isEmpty else {return}
        let origin = editor.textContainerOrigin
        let visible = editor.visibleRect.offsetBy(dx:-origin.x,dy:-origin.y)
        let glyphs = layout.glyphRange(forBoundingRect:visible,in:container)
        guard glyphs.length > 0 else {return}
        let chars = layout.characterRange(forGlyphRange:glyphs,actualGlyphRange:nil)
        let font = numberFont
        let selection = editor.selectedRange()
        for i in index.line(at:chars.location)...index.line(at:NSMaxRange(chars)-1) {
            let glyph = layout.glyphIndexForCharacter(at:index.starts[i])
            let fragment = layout.lineFragmentRect(forGlyphAt:glyph,effectiveRange:nil)
            let local = convert(fragment.offsetBy(dx:origin.x,dy:origin.y),from:editor)
            let box = CGRect(x:0,y:local.minY,width:bounds.width,height:local.height)
            hits.append((box,i))
            let isSelected = selection.length > 0 && NSIntersectionRange(selection,index.selection(i,i)!).length > 0
            let label = NSAttributedString(string:String(i+1),attributes:[.font:font,.foregroundColor:isSelected ? ink : NSColor.secondaryLabelColor])
            let baseline = fragment.minY + origin.y + layout.location(forGlyphAt:glyph).y
            let y = convert(NSPoint(x:0,y:baseline),from:editor).y
            let top = isFlipped ? y-font.ascender : y+font.descender
            let labelRect = NSRect(x:bounds.maxX-label.size().width-7,y:top,
                                   width:label.size().width,height:label.size().height)
            guard bounds.insetBy(dx:0,dy:-2).contains(labelRect) else { continue }
            label.draw(at:NSPoint(x:labelRect.minX,y:max(bounds.minY,min(labelRect.minY,bounds.maxY-labelRect.height))))
        }
    }
    override func mouseDown(with event:NSEvent) {
        let pt = convert(event.locationInWindow,from:nil)
        guard let editor = clientView as? NSTextView,let line = hits.first(where:{$0.0.contains(pt)})?.1 else {return}
        if anchor == nil || !event.modifierFlags.contains(.shift) {anchor = line}
        guard let range = index.selection(anchor ?? line,line) else {return}
        editor.window?.makeFirstResponder(editor)
        editor.setSelectedRange(range)
        needsDisplay = true
    }
}

// Match literals and comments first so their contents are never recolored.
enum GoInk {
    static let tokens = try! NSRegularExpression(pattern: #"(//[^\r\n]*|/\*[\s\S]*?(?:\*/|\z))|("[^"\\\r\n]*+(?:\\.[^"\\\r\n]*+)*+"?|'(?:\\.|[^'\\\r\n])*'?)|(`[^`]*`?)|\b(break|default|func|interface|select|case|defer|go|map|struct|chan|else|goto|package|switch|const|fallthrough|if|range|type|continue|for|import|return|var)\b|\b(true|false|nil|iota|0[xX][\da-fA-F_]+|\d[\d_]*(?:\.\d+)?(?:[eE][+-]?\d+)?i?)\b|\b([\p{L}_][\p{L}\p{N}_]*)(?=[ \t]*\()|\b(bool|string|any|comparable|byte|rune|error|u?int(?:8|16|32|64)?|uintptr|float(?:32|64)|complex(?:64|128)|\p{Lu}[\p{L}\p{N}_]*)\b"#)
    static func apply(_ output: NSMutableAttributedString, dark: Bool) {
        let text = output.string
        let palette = (dark
          ? [0x91A499,0xF5AE87,0xF5AE87,0xD69BFA,0xEDCA80,0x8CAFFF,0x70D6CA]
          : [0x526E60,0xAA401D,0xAA401D,0x88319F,0x886000,0x2057AD,0x006A70]).map { rgb in
            NSColor(srgbRed:CGFloat(rgb >> 16)/255,green:CGFloat((rgb >> 8)&255)/255,blue:CGFloat(rgb&255)/255,alpha:1)
        }
        tokens.enumerateMatches(in:text,range:NSRange(location:0,length:output.length)) { match,_,_ in
            guard let match else { return }
            for i in 1..<match.numberOfRanges where match.range(at:i).location != NSNotFound {
                output.addAttribute(.foregroundColor,value:palette[i-1],range:match.range)
                break
            }
        }
    }
}
