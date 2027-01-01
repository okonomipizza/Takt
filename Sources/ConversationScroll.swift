import SwiftUI

struct ConversationJump:Equatable {
    let id = UUID()
    let message:String
    let session:String
    let branch:String

    func scoped(session:String?,branch:String?) -> Self? {
        self.session == session && self.branch == branch ? self:nil
    }
}

struct ConversationScroll<Content:View>:View {
    let initial:String?
    let latest:String?
    var jump:ConversationJump? = nil
    let save:(String?)->Void
    @ViewBuilder let content:()->Content
    @LocalState private var top:String?
    @LocalState private var following = true
    @LocalState private var manual = false
    @LocalState private var started = false

    var body:some View {
        ScrollViewReader {proxy in
            VStack(spacing:0) {
                ScrollView {content()}
                    .defaultScrollAnchor(.bottom)
                    .scrollPosition(id:$top,anchor:.top)
                    .onAppear {
                        guard !started else {return}
                        started = true
                        following = initial == nil
                        if let initial {proxy.scrollTo(initial,anchor:.top)}
                    }
                    // A banner, a resized window or a reflowed reply can move the
                    // bottom even while the last message ID stays the same.
                    .onScrollGeometryChange(for:CGSize.self) { geometry in
                        CGSize(width:geometry.containerSize.width,
                               height:geometry.contentSize.height-geometry.containerSize.height)
                    } action: { _,_ in
                        guard started,following,!manual,let latest else {return}
                        proxy.scrollTo(latest,anchor:.bottom)
                    }
                    .onScrollPhaseChange {_,phase,context in
                        if phase == .interacting {manual = true}
                        guard phase == .idle,manual else {return}
                        manual = false
                        let geometry = context.geometry
                        if geometry.visibleRect.maxY >= geometry.contentSize.height-3 {
                            following = true
                            save(nil)
                        } else if let top {
                            following = false
                            save(top)
                        }
                    }
                    .onChange(of:jump,initial:true) {_,request in
                        guard let request else {return}
                        manual = false
                        following = false
                        save(request.message)
                        proxy.scrollTo(request.message,anchor:.top)
                    }
                    .onChange(of:latest) {_,message in
                        if following,!manual,let message {proxy.scrollTo(message,anchor:.bottom)}
                    }

                if !following,let latest {
                    Button("最新へ",systemImage:"arrow.down"){
                        manual = false
                        following = true
                        save(nil)
                        proxy.scrollTo(latest,anchor:.bottom)
                    }.buttonStyle(.plain).padding(8).lens(14).padding(.vertical,6)
                }
            }
        }
    }
}
