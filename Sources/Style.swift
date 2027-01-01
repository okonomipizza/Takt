import SwiftUI

typealias LocalState<T> = SwiftUI.State<T>

extension Color {
    init(rgb: Int) {
        self.init(red:Double(rgb>>16)/255,green:Double((rgb>>8)&255)/255,blue:Double(rgb&255)/255)
    }
    static let mintInk = Color(rgb:0x67e3be)
    static let roseInk = Color(rgb:0xff93a2)
}

struct Lens: ViewModifier {
    @Environment(\.colorScheme) var scheme
    @AppStorage("takt.gloss") var shine = 0.45
    var radius: CGFloat
    func body(content:Content) -> some View {
        let shape = RoundedRectangle(cornerRadius:radius,style:.continuous)
        let dark = scheme == .dark
        content.background {
            shape.fill(dark ? Color(rgb:0x303443) : Color(rgb:0xe9eefa))
                .overlay(shape.fill(LinearGradient(stops:[
                    .init(color:.white.opacity(shine*0.54),location:0),
                    .init(color:.white.opacity(shine*0.05),location:0.46),
                    .init(color:Color(rgb:0x829bfb).opacity(shine*0.12),location:0.68),
                    .init(color:.white.opacity(shine*0.24),location:1)
                ],startPoint:.topLeading,endPoint:UnitPoint(x:0.36,y:1.45))))
                .overlay(shape.strokeBorder(LinearGradient(colors:[.white.opacity(shine),.white.opacity(0.06),Color.accentColor.opacity(shine*0.4)],startPoint:.top,endPoint:.bottom)))
        }
    }
}
extension View {
    func lens(_ r: CGFloat = 12) -> some View { modifier(Lens(radius:r)) }
}

struct Pulse: View {
    let accent:Color
    let feedback:VoiceFeedback
    var volume:Double? = nil
    var showIcons = true
    var iconsOnly = false
    @Environment(\.accessibilityReduceMotion) private var systemReduce
    var stationary = false
    private var reduce:Bool {systemReduce || stationary}
    static let labels = ["待機","録音中","意図判定","送信完了","承認待ち","エラー","送信中","送信完了・承認待ち"]
    private static let icons = ["magnifyingglass.circle","paperplane","checkmark.shield","exclamationmark.circle"]

    private func icon(_ index:Int,_ beat:Double) -> some View {
        let state = feedback.signals[index]
        let active = state != .off
        let color = index == 3 ? Color.red : index == 2 ? .orange : accent
        let intensity = state == .working && !reduce ? 0.48 + 0.52*beat : 1
        return Image(systemName:Self.icons[index])
            .symbolVariant(state == .confirmed ? .fill:.none)
            .font(.system(size:16)).frame(width:18,height:22)
            .foregroundStyle(active ? color : Color.secondary.opacity(0.45))
            .shadow(color:active ? color.opacity(0.75*intensity) : .clear,radius:5*intensity)
            .opacity(intensity)
            .help(index == 1 && state == .working ? "送信中" : Self.labels[index+2])
    }

    var body:some View {
        TimelineView(.animation(minimumInterval:0.05,paused:reduce)) { tick in
            let t = reduce ? 0.58 : tick.date.timeIntervalSinceReferenceDate
            let beat = VoiceFeedback.heartbeat(t)
            let glow = reduce ? 1.0 : beat
            let wave = feedback.recording ? accent : Color(white:0.56+0.44*glow)
            HStack(spacing:12) {
                if !iconsOnly {
                Canvas { context,size in
                    let step = size.width/32
                    for i in 0..<32 {
                        let h = feedback.recording ? 3+abs(sin(t*7+Double(i)*1.6))*18*(volume ?? 1) : 3
                        let rect = CGRect(x:step*CGFloat(i),y:(size.height-h)/2,width:step*0.69,height:h)
                        context.fill(Path(roundedRect:rect,cornerRadius:2),with:.color(wave))
                    }
                }.frame(height:25).shadow(color:wave.opacity(glow),radius:3+4*glow)
                 .opacity(0.5+0.5*glow)
                }
                if showIcons {ForEach(0..<4,id:\.self) { index in icon(index,beat) }}
            }
        }.frame(height:25)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(feedback.labels.joined(separator:"、"))
        .help(iconsOnly ? "左から、意図判定・送信・承認待ち・エラー" : feedback.labels.joined(separator:"、"))
    }
}

struct CodeSheet: View {
    let text:String
    let diff:Bool
    let size:Double
    let accent:Color
    @Environment(\.colorScheme) var scheme
    var body: some View {
        let rows = text.components(separatedBy:"\n")
        GeometryReader { geo in
        ScrollView([.horizontal,.vertical]) {
            LazyVStack(alignment:.leading,spacing:0) {
                ForEach(rows.indices,id:\.self) { i in
                    let row = rows[i]
                    let add = diff && row.hasPrefix("+")
                    let del = diff && row.hasPrefix("-")
                    let color:Color = add ? (scheme == .dark ? .mintInk : Color(rgb:0x087459)) : del ? (scheme == .dark ? .roseInk : Color(rgb:0xaf3547)) : .primary
                    HStack(spacing:11) {
                        Text(String(i+1-(diff && i>5 ? 1:0))).foregroundStyle(.secondary).frame(width:25,alignment:.trailing)
                        Text(highlight(row)).fixedSize().foregroundStyle(color).textSelection(.enabled)
                    }.padding(.horizontal,9).frame(minHeight:size*2).frame(maxWidth:.infinity,alignment:.leading)
                        .background(color.opacity(add || del ? 0.115 : 0))
                }
            }.font(.system(size:size,design:.monospaced)).frame(minWidth:geo.size.width,alignment:.leading)
        }
        }
    }
    private func highlight(_ row:String) -> AttributedString {
        var line = AttributedString(row)
        for word in ["final","class","struct","import","func","guard","let","var","else","return","async","throws","private","case","enum"] {
            if let r = line.range(of:word+" ") { line[r].foregroundColor = accent }
        }
        return line
    }
}

struct FollowingScroll<Content:View>:View {
    let selection:String?
    @ViewBuilder var content:()->Content
    var body:some View {
        ScrollViewReader { proxy in
            ScrollView {content()}
                .task(id:selection) {
                    guard let selection,!selection.isEmpty else {return}
                    await Task.yield()
                    guard !Task.isCancelled else {return}
                    proxy.scrollTo(selection)
                }
        }
    }
}
