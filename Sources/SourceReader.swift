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
    var sourcePath = ""
    var firstLine = 1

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
    static func fixLineHeight(_ style:NSMutableParagraphStyle,size:CGFloat) {
        let height = ceil(size * 1.6)
        style.minimumLineHeight = height
        style.maximumLineHeight = height
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let editor = scroll.documentView as! NSTextView
        let coordinator = context.coordinator
        let dark = context.environment.colorScheme == .dark
        let key = "\(firstLine):\(sourcePath):\(size):\(accent):\(dark):\(diff)"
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
        if prose { style.lineSpacing = 5 }
        else { Self.fixLineHeight(style,size:size) }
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
        if !sourcePath.isEmpty && !diff { SourceInk.apply(output,path:sourcePath,dark:dark) } else if !prose && !diff,let keywords = try? NSRegularExpression(pattern:#"\b(class|let|var|func|async|case|guard|return|struct|if|else|enum|throw|try|import|final|private|public|await|throws|for|switch|protocol|actor)\b"#) {
            keywords.enumerateMatches(in:text,range:whole) { m,_,_ in
                if let m { output.addAttribute(.foregroundColor,value:ink,range:m.range) }
            }
        }
        if let ruler = scroll.verticalRulerView as? LineRuler {
            if changed || ruler.index.starts.isEmpty {
                ruler.index = LineIndex(text)
                ruler.anchor = nil
            }
            ruler.firstLine = firstLine
            ruler.fontSize = max(9,size-2)
            ruler.ink = ink
            let digits = max(2, String(firstLine + ruler.index.starts.count - 1).count)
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
    var firstLine = 1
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
            let label = NSAttributedString(string:String(firstLine+i),attributes:[.font:font,.foregroundColor:isSelected ? ink : NSColor.secondaryLabelColor])
            let scale = window?.backingScaleFactor ?? 2
            let top = ((box.midY - label.size().height / 2) * scale).rounded() / scale
            label.draw(at:NSPoint(x:bounds.maxX-label.size().width-7,y:top))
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
    static func palette(_ dark:Bool) -> [NSColor] {
        return (dark
          ? [0x91A499,0xF5AE87,0xF5AE87,0xD69BFA,0xEDCA80,0x8CAFFF,0x70D6CA]
          : [0x526E60,0xAA401D,0xAA401D,0x88319F,0x886000,0x2057AD,0x006A70]).map { rgb in
            NSColor(srgbRed:CGFloat(rgb >> 16)/255,green:CGFloat((rgb >> 8)&255)/255,blue:CGFloat(rgb&255)/255,alpha:1)
        }
    }
    static func apply(_ output: NSMutableAttributedString, dark: Bool, using tokens:NSRegularExpression = GoInk.tokens) {
        let text = output.string
        let palette = palette(dark)
        tokens.enumerateMatches(in:text,range:NSRange(location:0,length:output.length)) { match,_,_ in
            guard let match else { return }
            for i in 1..<match.numberOfRanges where match.range(at:i).location != NSNotFound {
                output.addAttribute(.foregroundColor,value:palette[i-1],range:match.range)
                break
            }
        }
    }
}

enum SourceInk {
    static let groups: [(String,String,String)] = [
        ("swift","slash","actor as associatedtype async await break case catch class continue default defer deinit do else enum extension fileprivate final for func guard if import in init inout internal is let nonisolated open private protocol public repeat return self some static struct super switch throws throw try typealias var weak where while"),
        ("js jsx mjs cjs ts tsx mts cts","slash","abstract as async await break case catch class const continue default delete do else enum export extends finally for from function if implements import in instanceof interface let new of private public readonly return static switch this throw try type typeof var void while yield"),
        ("rs","slash","as async await break const continue crate dyn else enum extern fn for if impl in let loop match mod move mut pub ref return self static struct super trait type unsafe use where while"),
        ("c h cpp hpp cc cxx java kt cs","slash","abstract auto break case catch class const continue default do else enum extends extern final for if implements import include inline interface namespace new package private protected public return static struct switch template this throw try typedef union using virtual void while"),
        ("py pyi","hash","and as assert async await break case class continue def del elif else except finally for from global if import in is lambda match nonlocal not or pass raise return try while with yield"),
        ("sh bash zsh fish","hash","begin break case cd continue do done echo elif else end esac exit export fi for function if in local return set switch then while"),
        ("nix","nix","assert else if in inherit let or rec then with"),
        ("json","none","true false null"),
        ("yaml yml toml","hash","true false null"),
        ("sql","sql","select insert into values update set delete from where group by join left inner on as order limit having create table alter drop primary key and or not distinct union")
    ]
    static let grammars: [String:NSRegularExpression] = {
        var result = [String:NSRegularExpression]()
        for (extensions,kind,words) in groups {
            let block = #"/\*[\s\S]*?(?:\*/|\z)"#
            let comments: String
            switch kind {
            case "hash": comments = #"#[^\r\n]*"#
            case "slash": comments = #"//[^\r\n]*|"# + block
            case "nix": comments = #"#[^\r\n]*|"# + block
            case "sql": comments = #"--[^\r\n]*|"# + block
            default: comments = "(?!)"
            }
            let keywords = words.replacingOccurrences(of:" ",with:"|")
            let flags = kind == "sql" ? "i" : ""
            let multiline = extensions.hasPrefix("py") ? ####""{3}[\s\S]*?(?:"{3}|\z)|'{3}[\s\S]*?(?:'{3}|\z)|"#### : ""
            let quoted = #""(?:[^"\\\r\n]|\\.)*+"?|'(?:[^'\\\r\n]|\\.)*+'?"#
            let pattern = #"(\#(comments))|(\#(multiline)\#(quoted))|("#
              + "\u{60}[^\u{60}]*\u{60}?"
              + #")|\b((?\#(flags):\#(keywords)))\b|\b(true|false|null|nil|None|True|False|0[xX][a-fA-F0-9_]+|\d[\d_]*(?:\.\d+)?(?:[eE][+-]?\d+)?)\b|\b([\p{L}_][\p{L}\p{N}_]*)(?=[ \t]*\()|\b(bool|string|number|int|float|double|char|usize|[iu](?:8|16|32|64)|\p{Lu}[\p{L}\p{N}_]*)\b"#
            guard let regex = try? NSRegularExpression(pattern:pattern) else { continue }
            for ext in extensions.split(separator:" ") { result[String(ext)] = regex }
        }
        return result
    }()
    static func apply(_ output: NSMutableAttributedString, path:String, dark:Bool) {
        let ext = (path as NSString).pathExtension.lowercased()
        #if TAKT_SYNTAX
        if TreeInk.apply(output,ext:ext,dark:dark) { return }
        #endif
        if ext == "go" { GoInk.apply(output,dark:dark) }
        else if let regex = grammars[ext] { GoInk.apply(output,dark:dark,using:regex) }
    }
}

#if TAKT_SYNTAX
enum TreeInk {
    static let languages = ["zig":"zig","zon":"zig","go":"go","swift":"swift","py":"python","pyi":"python","rs":"rust","nix":"nix","ts":"typescript","cts":"typescript","mts":"typescript","tsx":"tsx","js":"javascript","jsx":"javascript","mjs":"javascript","cjs":"javascript","c":"c","h":"c","cc":"cpp","cpp":"cpp","hpp":"cpp","cxx":"cpp"]
    static func apply(_ output:NSMutableAttributedString,ext:String,dark:Bool) -> Bool {
        guard let language = languages[ext], output.length > 0, output.length <= 1048576 else { return false }
        let base = ProcessInfo.processInfo.environment["TAKT_SYNTAX_TEST_DIR"].map { URL(fileURLWithPath:$0) } ?? Bundle.main.resourceURL
        guard let base else { return false }
        var queries = [language]
        if language == "tsx" || language == "typescript" { queries = ["javascript","typescript"] }
        if language == "cpp" { queries = ["c","cpp"] }
        let text = Array(output.string.utf16)
        var colors = [UInt8](repeating:0,count:text.count)
        var ok = false
        for name in queries {
            guard let query = try? String(contentsOf:base.appendingPathComponent(name+".scm"),encoding:.utf8) else { continue }
            if takt_highlight(language,query,text,UInt32(text.count),&colors) != 0 { ok = true }
        }
        guard ok else { return false }
        let palette = GoInk.palette(dark)
        var start = 0
        while start < colors.count {
            let code = colors[start]
            var end = start+1
            while end < colors.count && colors[end] == code { end += 1 }
            if code != 0 {
                output.addAttribute(.foregroundColor,value:palette[Int(code)-1],range:NSRange(location:start,length:end-start))
            }
            start = end
        }
        return true
    }
}
#endif
