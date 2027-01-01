import Foundation
@main struct TestVT {
 static func main() {
    let raw = "ビルド\n\u{1b}[31merror\u{1b}[0m\r\u{1b}[2K完了\n"
    let output = TerminalText.render(raw)
    print(output.debugDescription)
    precondition(output == "ビルド\n完了\n")
    print("PASS libghostty-vt / UTF-8 / ANSI / CR / erase")
 }
}
