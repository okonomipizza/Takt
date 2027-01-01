import SwiftUI
import AppKit
typealias LocalState<T> = SwiftUI.State<T>
struct Failure:Error {init(_ description:String){}}
@main struct ShellUI {
    @MainActor static func main()async throws {
        _ = NSApplication.shared
        let dir=URL(fileURLWithPath:"/private/tmp/takt-ui-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer {try? FileManager.default.removeItem(at:dir)}
        try "PROMPT='takt> '; RPROMPT=''\n".write(to:dir.appendingPathComponent(".zshrc"),atomically:true,encoding:.utf8)
        let server=Process()
        server.environment=ProcessInfo.processInfo.environment.merging(["HOME":dir.path,"ZDOTDIR":dir.path,"HISTFILE":"/dev/null","PS1":"takt % "]){_,v in v}
        server.executableURL=URL(fileURLWithPath:CommandLine.arguments[1])
        let socket=dir.appendingPathComponent("s").path
        server.arguments=["daemon",socket,dir.path]
        try server.run()
        defer {if server.isRunning {server.terminate()};server.waitUntilExit()}
        for _ in 0..<100 where !FileManager.default.fileExists(atPath:socket){try await Task.sleep(for:.milliseconds(20))}
        let target=ShellTarget(root:dir,session:"test")
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:720,height:440),styleMask:[.titled,.closable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        func console(_ view:NSView)->NSTextView? {
            if let editor=view as? NSTextView{return editor}
            for child in view.subviews {if let found=console(child){return found}}
            return nil
        }
        for round in 0...1 {
            let host=NSHostingView(rootView:ShellView(target:target,size:14).background(round==0 ? Color(white:0.13):Color(white:0.97)).environment(\.colorScheme,round==0 ? .dark:.light))
            window.contentView=host
            window.orderFront(nil)
            host.layoutSubtreeIfNeeded()
            for _ in 0..<100 where console(host)?.string.isEmpty != false {try await Task.sleep(for:.milliseconds(40))}
            guard let editor=console(host),!editor.string.isEmpty,editor.bounds.width>200 else {throw Failure("editor")}
            let text=round==0 ? "export TAKT_UI=246; echo 開始済み":"echo 継続=$TAKT_UI; exit"
            let expected=round==0 ? "開始済み":"継続=246"
            editor.keyDown(with:NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,characters:"e",charactersIgnoringModifiers:"e",isARepeat:false,keyCode:14)!)
            editor.insertText(String(text.dropFirst()),replacementRange:NSRange(location:NSNotFound,length:0))
            editor.keyDown(with:NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,characters:"\r",charactersIgnoringModifiers:"\r",isARepeat:false,keyCode:36)!)
            for _ in 0..<100 where !editor.string.contains(expected){try await Task.sleep(for:.milliseconds(40))}
            guard editor.string.contains(expected) else {throw Failure("output")}
            try await Task.sleep(for:.milliseconds(150))
            let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds)!
            host.cacheDisplay(in:host.bounds,to:bitmap)
            try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[2]+String(round)+".png"))
            window.contentView=nil
            try await Task.sleep(for:.milliseconds(150))
        }
        window.close()
        print("PASS shell UI / input / Return / view replacement / reconnect / Japanese / dark and light")
    }
}
