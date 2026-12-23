import SwiftUI

enum Motion {
    static let hover = 0.12
    static let tab = 0.16
    static let fold = 0.20
    static let panel = 0.24
    static let appear = 0.18
    static let dismiss = 0.14
    #if OCTOMARK_QA
    static let forceReduced = ProcessInfo.processInfo.arguments.contains("--reduce-motion")
    #endif
    static func ease(_ seconds:Double,reduce:Bool) -> Animation? {
        #if OCTOMARK_QA
        if forceReduced {return nil}
        #endif
        return reduce ? nil : .timingCurve(0.40,0,0.22,1,duration:seconds)
    }
    static func slide(_ edge:Edge,reduce:Bool) -> AnyTransition {
        reduce ? .identity : .move(edge:edge).combined(with:.opacity)
    }
}

private struct ComponentMotion<Value:Equatable>:ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduce
    let duration:Double
    let value:Value
    func body(content:Content) -> some View {
        content.animation(Motion.ease(duration,reduce:reduce),value:value)
    }
}

extension View {
    func motion<Value:Equatable>(_ duration:Double,value:Value) -> some View {
        modifier(ComponentMotion(duration:duration,value:value))
    }

    // A container may move this view, but its children own their own animations.
    func independentMotion() -> some View {
        transaction { $0.animation = nil }
    }

    func disclosureRotation(_ expanded:Bool) -> some View {
        rotationEffect(.degrees(expanded ? 90 : 0)).motion(Motion.fold,value:expanded)
    }
}

/// Crossfade only the changing page. Do not give its controls or document layout
/// the transaction that swaps the two pages.
struct PageSwap<Key:Hashable,Content:View>:View {
    let key:Key
    var duration = Motion.appear
    @ViewBuilder var content:()->Content
    var body:some View {
        ZStack {
            content().independentMotion().id(key).transition(.opacity)
        }.motion(duration,value:key)
    }
}

/// A transition on a removed row alone cannot reserve its space as it closes.
/// Animate the viewport instead, keeping the child at its natural size until zero.
struct Fold<Content:View>:View {
    let expanded:Bool
    var axis:Axis = .vertical
    @ViewBuilder var content:()->Content
    var body:some View {
        FoldViewport(fraction:expanded ? 1:0,axis:axis,content:content)
            .allowsHitTesting(expanded)
            .accessibilityHidden(!expanded)
            .motion(axis == .horizontal ? Motion.panel : Motion.fold,value:expanded)
    }
}

private struct FoldViewport<Content:View>:View, Animatable {
    var fraction:CGFloat
    let axis:Axis
    let content:()->Content
    var animatableData:CGFloat {
        get {fraction}
        set {fraction = newValue}
    }
    var body:some View {
        FoldLayout(fraction:fraction,axis:axis) {
            if fraction > 0 {
                content().transition(.identity)
            }
        }
        .clipped().opacity(Double(fraction))
        .independentMotion()
    }
}

private struct FoldLayout:Layout {
    let fraction:CGFloat
    let axis:Axis
    private func fullSize(_ proposal:ProposedViewSize) -> ProposedViewSize {
        axis == .vertical ? .init(width:proposal.width,height:nil) : .init(width:nil,height:proposal.height)
    }
    func sizeThatFits(proposal:ProposedViewSize,subviews:Subviews,cache:inout ()) -> CGSize {
        guard let child = subviews.first else {return .zero}
        var size = child.sizeThatFits(fullSize(proposal))
        if axis == .vertical { size.height *= fraction } else { size.width *= fraction }
        return size
    }
    func placeSubviews(in bounds:CGRect,proposal:ProposedViewSize,subviews:Subviews,cache:inout ()) {
        subviews.first?.place(at:bounds.origin,anchor:.topLeading,proposal:fullSize(.init(bounds.size)))
    }
}
