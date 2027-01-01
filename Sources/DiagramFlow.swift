import SwiftUI

struct DiagramStep {
    struct Link:Identifiable {
        let id:Int
        let node:Artifact.Node
        let label:String?
    }
    let node:Artifact.Node
    let inputs,outputs:[Link]
    init(_ item:Artifact,focus:String) {
        let nodes = item.content.nodes
        let edges = item.content.edges
        let junction = nodes.first { node in edges.filter{$0.from == node.id}.count > 1 }
        let current = nodes.first{$0.id == focus} ?? junction ?? nodes.first{n in edges.contains{$0.from == n.id}} ?? nodes[0]
        node = current
        func neighbors(_ incoming:Bool)->[Link] {
            edges.enumerated().compactMap { index,edge in
                guard (incoming ? edge.to : edge.from) == current.id,
                      let target = nodes.first(where:{$0.id == (incoming ? edge.from:edge.to)}) else {return nil}
                return Link(id:index,node:target,label:edge.label)
            }
        }
        inputs = neighbors(true)
        outputs = neighbors(false)
    }

    func quote(_ item:Artifact,message:String)->ContextTray.Item? {
        guard let base = item.quoteNode(node.id,message:message) else {return nil}
        func edge(_ source:String,_ link:Link,_ target:String)->String {
            source+" → "+target+(link.label.map{"（"+$0+"）"} ?? "")
        }
        let lines = inputs.filter{$0.node.id != node.id}.map{edge($0.node.label,$0,node.label)}
            + outputs.map{edge(node.label,$0,$0.node.label)}
        let text = ([base.text]+lines).joined(separator:"\n")
        return .init(text:String(text.prefix(4000))+(text.count > 4000 ? "\n…（抜粋）":""),pinned:false)
    }
}

struct DiagramPointer:Equatable {
    let version:VisualHistory.Entry.Key
    let quote:ContextTray.Item

    init?(_ item:Artifact,message:String,focus:String) {
        guard item.page == 2,!item.content.nodes.isEmpty,
              let quote = DiagramStep(item,focus:focus).quote(item,message:message) else {return nil}
        self.version = .init(message:message,artifact:item.id)
        self.quote = quote
    }
    func resolve(_ entry:(String,Artifact)?) -> ContextTray.Item? {
        guard let entry,entry.1.page == 2,version.message == entry.0,version.artifact == entry.1.id else {return nil}
        return quote
    }
}

struct DiagramFlow:View {
    let item:Artifact
    let accent:Color
    @Binding var focus:String
    let visit:(Artifact.Destination)->Void
    let choose:(String)->Void
    let message:String?
    let cite:((ContextTray.Item)->Void)?

    private func wires(_ count:Int,incoming:Bool)->some View {
        Canvas { context,size in
            let middle = size.width/2
            for i in 0..<count {
                let x = size.width*(CGFloat(i)+0.5)/CGFloat(count)
                let start = incoming ? x:middle, end = incoming ? middle:x
                let y = size.height-2
                var line = Path()
                line.move(to:CGPoint(x:start,y:0))
                line.addCurve(to:CGPoint(x:end,y:y),control1:CGPoint(x:start,y:y*0.65),control2:CGPoint(x:end,y:y*0.35))
                line.move(to:CGPoint(x:end-4,y:y-5))
                line.addLine(to:CGPoint(x:end,y:y))
                line.addLine(to:CGPoint(x:end+4,y:y-5))
                context.stroke(line,with:.color(accent.opacity(0.8)),style:StrokeStyle(lineWidth:1.5,lineCap:.round,lineJoin:.round))
            }
        }.frame(height:count == 1 ? 24:38).accessibilityHidden(true)
    }

    private func links(_ links:[DiagramStep.Link],incoming:Bool)->some View {
        let columns = min(2,links.count)
        return VStack(spacing:0) {
            if links.count > 2 {
                Text(incoming ? "この処理への入力 · "+String(links.count) : "この処理からの分岐 · "+String(links.count))
                    .font(.caption).foregroundStyle(.secondary).padding(.vertical,8)
            } else if !incoming {wires(columns,incoming:false)}
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:10),count:columns),spacing:8) {
                ForEach(links) { link in
                    Button {choose(link.node.id)} label:{
                        VStack(spacing:5) {
                            if links.count > 2 {
                                Image(systemName:"arrow.down").foregroundStyle(accent).font(.caption)
                            }
                            if let label = link.label {
                                Text(verbatim:label).font(.caption.weight(.semibold)).foregroundStyle(accent)
                            }
                            Text(verbatim:link.node.label).font(.callout.weight(.medium))
                        }.multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true)
                            .padding(10).frame(maxWidth:.infinity,minHeight:46)
                            .background(accent.opacity(0.09),in:RoundedRectangle(cornerRadius:12))
                            .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(accent.opacity(0.22)))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityHint(incoming ? "前の処理を表示":"次の処理を表示")
                }
            }
            if incoming && links.count <= 2 {wires(columns,incoming:true)}
            if links.count > 2 && incoming {wires(1,incoming:true)}
        }
    }

    var body:some View {
        let step = DiagramStep(item,focus:focus)
        VStack(spacing:0) {
            HStack {
                Menu {
                    ForEach(item.content.nodes){node in
                        Button {choose(node.id)} label:{Text(verbatim:node.label)}
                    }
                } label:{Label("要素を選択",systemImage:"point.3.connected.trianglepath.dotted")}
                Spacer()
                if let message,let cite {
                    Button("前後を引用",systemImage:"quote.bubble"){
                        if let entry = step.quote(item,message:message) {cite(entry)}
                    }.buttonStyle(.plain).foregroundStyle(accent)
                }
            }.padding(.bottom,12)
            if !step.inputs.isEmpty {links(step.inputs,incoming:true)}
            VStack(spacing:8) {
                Text(verbatim:step.node.label).font(.headline).multilineTextAlignment(.center).textSelection(.enabled)
                if let link = step.node.sourceLink {
                    Button {visit(link)} label:{
                        HStack {
                            Image(systemName:"doc.text")
                            Text(verbatim:link.title)
                        }
                    }.font(.caption.monospaced()).buttonStyle(.plain).foregroundStyle(accent)
                }
            }.padding(14).frame(maxWidth:.infinity)
                .background(accent.opacity(0.18),in:RoundedRectangle(cornerRadius:15))
                .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(accent.opacity(0.75)))
            if !step.outputs.isEmpty {links(step.outputs,incoming:false)}
        }
    }
}
