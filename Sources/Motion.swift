import SwiftUI

/// Motion is scoped to the changing control. Typing and document reflow never
/// inherit the sidebar or tab animations.
enum Motion {
    static let hover = 0.12
    static let tab = 0.16
    static let fold = 0.20
    static let panel = 0.24
    static let appear = 0.18
    static let dismiss = 0.14
    static func ease(_ seconds:Double,reduce:Bool) -> Animation? {
        reduce ? nil : .timingCurve(0.40,0,0.22,1,duration:seconds)
    }
    static func slide(_ edge:Edge,reduce:Bool) -> AnyTransition {
        reduce ? .identity : .move(edge:edge).combined(with:.opacity)
    }
    static func bar(reduce:Bool) -> AnyTransition {
        reduce ? .identity : .asymmetric(insertion:.offset(y:-8).combined(with:.opacity),
                                          removal:.offset(y:-5).combined(with:.opacity))
    }
}

/// Clipping the full-size subtree keeps line breaks and row heights stable during a fold.
struct Fold: AnimatableModifier {
    var amount:CGFloat
    var animatableData:CGFloat {
        get {amount}
        set {amount = newValue}
    }
    func body(content:Content) -> some View {
        AnimatedHeight(factor:amount) {
            content.fixedSize(horizontal:false,vertical:true)
        }.clipped().opacity(Double(amount))
    }
}
struct AnimatedHeight:Layout {
    var factor:CGFloat
    var animatableData:CGFloat {
        get {factor}
        set {factor = newValue}
    }
    func sizeThatFits(proposal:ProposedViewSize,subviews:Subviews,cache:inout ()) -> CGSize {
        guard let view = subviews.first else {return .zero}
        let size = view.sizeThatFits(ProposedViewSize(width:proposal.width,height:nil))
        return CGSize(width:size.width,height:size.height * max(0,factor))
    }
    func placeSubviews(in bounds:CGRect,proposal:ProposedViewSize,subviews:Subviews,cache:inout ()) {
        subviews.first?.place(at:bounds.origin,anchor:.topLeading,proposal:ProposedViewSize(width:bounds.width,height:nil))
    }
}
extension View {
    func expandable(_ reduce:Bool) -> some View {
        transition(reduce ? .identity : .modifier(active:Fold(amount:0),identity:Fold(amount:1)))
    }
}
