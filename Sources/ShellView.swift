#if TAKT_GHOSTTY
import SwiftUI
import AppKit

private struct ShellOutput:NSViewRepresentable {
    let page:ShellPage
    let font:NSFont
    let input:(String)->Void
    final class Console:NSTextView {
        var caret:Int? {didSet{needsDisplay=true}}
        override func draw(_ dirtyRect:NSRect){
            super.draw(dirtyRect)
            guard let caret,let manager=layoutManager,let container=textContainer else{return}
            manager.ensureLayout(for:container)
            let point:NSPoint
            if caret<string.utf16.count {
                let glyph=manager.glyphIndexForCharacter(at:caret)
                point=manager.boundingRect(forGlyphRange:NSRange(location:glyph,length:1),in:container).origin
            } else if string.isEmpty || string.last=="\n" {
                point=NSPoint(x:container.lineFragmentPadding,y:manager.extraLineFragmentRect.minY)
            } else {
                let glyph=manager.glyphIndexForCharacter(at:caret-1)
                let rect=manager.boundingRect(forGlyphRange:NSRange(location:glyph,length:1),in:container)
                point=NSPoint(x:rect.maxX,y:rect.minY)
            }
            NSColor.controlAccentColor.setFill()
            NSRect(x:textContainerOrigin.x+point.x,y:textContainerOrigin.y+point.y,width:2,height:manager.defaultLineHeight(for:font ?? .systemFont(ofSize:13))).fill()
        }
        var transmit:(String)->Void = {_ in}
        override func keyDown(with event:NSEvent){
            if event.modifierFlags.contains(.command){super.keyDown(with:event);return}
            let seq:[UInt16:String] = [123:"\u{1b}[D",124:"\u{1b}[C",125:"\u{1b}[B",126:"\u{1b}[A",51:"\u{7f}",117:"\u{1b}[3~",115:"\u{1b}[H",119:"\u{1b}[F",36:"\r",76:"\r",48:"\t",53:"\u{1b}"]
            if hasMarkedText(){super.keyDown(with:event);return}
            if let s=seq[event.keyCode] {transmit(s);return}
            if event.modifierFlags.contains(.control),let chars=event.characters {transmit(chars);return}
            interpretKeyEvents([event])
        }
        override func insertText(_ string:Any,replacementRange:NSRange){
            if hasMarkedText(){unmarkText()}
            if let text = string as? String {transmit(text)}
            else if let text = string as? NSAttributedString {transmit(text.string)}
        }
        override func paste(_ sender:Any?) {
            guard let text = NSPasteboard.general.string(forType:.string),!text.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains) else {NSSound.beep();return}
            transmit(text)
        }
        override func performKeyEquivalent(with event:NSEvent)->Bool {
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask)==[.command],event.charactersIgnoringModifiers=="v"{paste(nil);return true}
            return super.performKeyEquivalent(with:event)
        }
    }
    func makeNSView(context:Context)->NSScrollView{
        let scroller = NSScrollView()
        scroller.hasVerticalScroller=true
        scroller.drawsBackground=false
        let view = Console(frame:.zero)
        view.autoresizingMask=[.width]
        view.isVerticallyResizable=true
        view.isEditable=false
        view.isSelectable=true
        view.drawsBackground=false
        view.textContainerInset=NSSize(width:6,height:6)
        view.textContainer?.widthTracksTextView=true
        scroller.documentView=view
        DispatchQueue.main.async {view.window?.makeFirstResponder(view)}
        return scroller
    }
    func updateNSView(_ scroller:NSScrollView,context:Context){
        guard let view=scroller.documentView as? Console else{return}
        view.transmit=input
        let text = page.text
        view.caret = page.exit == nil ? page.caret:nil
        if view.string != text || view.font != font {
            let follow = view.visibleRect.maxY >= view.bounds.maxY-12
            view.string=text;view.font=font;view.textColor = .labelColor
            if follow {view.scrollToEndOfDocument(nil)}
        }
    }
}

struct ShellView:View {
    let target:ShellTarget
    let size:Double
    @Environment(\.dismiss) private var dismiss
    @LocalState private var page = ShellPage(text:"",caret:0,exit:nil,truncated:false)
    @LocalState private var keys=Data()
    @LocalState private var ready=false
    @LocalState private var error=""
    @LocalState private var stop=false
    @LocalState private var confirm=false
    @LocalState private var cols:UInt16=80
    @LocalState private var rows:UInt16=24
    @LocalState private var retry=0
    private var font:NSFont{.monospacedSystemFont(ofSize:size,weight:.regular)}
    var body:some View {
        VStack(spacing:12){
            HStack{
                Image(systemName:"terminal")
                Text(verbatim:target.root.lastPathComponent).lineLimit(1).font(.headline)
                Text(page.exit.map{"exit "+String($0)} ?? (ready ? "zsh":"接続中…")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if page.truncated {Text("末尾のみ").font(.caption)}
                if !error.isEmpty {Button("再接続"){retry+=1}}
                else if page.exit != nil {Button("新しいシェル"){stop=true}.disabled(!ready)}
                else {Button("シェルを終了",role:.destructive){confirm=true}.disabled(!ready)}
                Button("閉じる"){dismiss()}.help("実行を継続したまま閉じる")
            }
            if !error.isEmpty {Text(error).foregroundStyle(.orange)}
            GeometryReader {g in
                ShellOutput(page:page,font:font){text in
                    guard ready,page.exit==nil,keys.count+text.utf8.count<=32768 else {NSSound.beep();return}
                    keys.append(contentsOf:text.utf8)
                }.onChange(of:g.size,initial:true){_,s in
                    cols=UInt16(max(2,min(512,Int((s.width-38)/("M" as NSString).size(withAttributes:[.font:font]).width))))
                    rows=UInt16(max(2,min(256,Int((s.height-12)/NSLayoutManager().defaultLineHeight(for:font)))))
                }
            }.background(.black.opacity(0.12),in:RoundedRectangle(cornerRadius:12))
            Text(page.exit == nil ? "閉じてもこのセッションのシェルは動き続けます。":"シェルは終了しました。新しいシェルを開くと、この出力は消去されます。").font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(minWidth:580,idealWidth:800,minHeight:360,idealHeight:510)
        .task(id:retry){await pump()}
        .alert("シェルを終了しますか？",isPresented:$confirm){
            Button("キャンセル",role:.cancel){}
            Button("終了",role:.destructive){stop=true}
        } message:{Text("この端末で実行中の処理が中断される場合があります。")}
    }
    @MainActor private func pump() async {
        let channel=ShellSession(target)
        error="";ready=false;keys.removeAll()
        do {
            try await channel.attach()
            while !Task.isCancelled {
                let closing=stop
                let restart=closing && page.exit != nil
                let input=keys
                keys.removeAll(keepingCapacity:true)
                if let next=try await channel.step(cols:cols,rows:rows,keys:input,close:closing){page=next}
                if closing {
                    if restart {
                        page=ShellPage(text:"",caret:0,exit:nil,truncated:false)
                        ready=false;stop=false
                        await channel.disconnect()
                        retry+=1
                        return
                    }
                    dismiss();break
                }
                ready=true
                try await Task.sleep(for:.milliseconds(page.exit == nil ? 40:300))
            }
        }catch{if !Task.isCancelled {self.error=error.localizedDescription}}
        ready=false;stop=false
        await channel.disconnect()
    }
}
#endif
