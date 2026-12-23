import SwiftUI
import UniformTypeIdentifiers

/// The active page meets the paper along its bottom edge.
private struct Leaf: Shape {
    func path(in r:CGRect) -> Path {
        let lip:CGFloat = 9, corner:CGFloat = 11
        var path = Path()
        path.move(to:CGPoint(x:r.minX-lip,y:r.maxY))
        path.addQuadCurve(to:CGPoint(x:r.minX,y:r.maxY-lip),control:CGPoint(x:r.minX,y:r.maxY))
        path.addLine(to:CGPoint(x:r.minX,y:r.minY+corner))
        path.addQuadCurve(to:CGPoint(x:r.minX+corner,y:r.minY),control:CGPoint(x:r.minX,y:r.minY))
        path.addLine(to:CGPoint(x:r.maxX-corner,y:r.minY))
        path.addQuadCurve(to:CGPoint(x:r.maxX,y:r.minY+corner),control:CGPoint(x:r.maxX,y:r.minY))
        path.addLine(to:CGPoint(x:r.maxX,y:r.maxY-lip))
        path.addQuadCurve(to:CGPoint(x:r.maxX+lip,y:r.maxY),control:CGPoint(x:r.maxX,y:r.maxY))
        path.closeSubpath()
        return path
    }
}

private let tabType = UTType(exportedAs:"studio.octomark.tab",conformingTo:.data)

struct TabStrip: View {
    @ObservedObject var app:Workspace
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Namespace private var indicator
    @State private var moving:UUID?
    @State private var destination:UUID?
    private let height = Brand.tabBarHeight
    private func reveal(_ id:UUID,in proxy:ScrollViewProxy) {
        if app.docs.first?.id == id {proxy.scrollTo("rail-start",anchor:.leading)}
        else if app.docs.last?.id == id {proxy.scrollTo("rail-end",anchor:.trailing)}
        else {proxy.scrollTo(id)}
    }
    var body:some View {
        GeometryReader { geo in
            let n = CGFloat(max(1,app.docs.count))
            let overflow = n*150 > geo.size.width-61
            let reserve:CGFloat = overflow ? 88 : 60
            let width = max(150,min(220,floor((geo.size.width-reserve) / n)))
            HStack(alignment:.center,spacing:0) {
                ScrollViewReader { scroll in
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack(alignment:.bottom,spacing:0) {
                            Color.clear.frame(width:9).id("rail-start")
                            ForEach(app.docs) { tab in
                                TabTitle(doc:tab,app:app,indicator:indicator,width:width)
                                    .id(tab.id).zIndex(tab === app.active ? 1:0)
                                    .transition(reduce ? .identity : .opacity.combined(with:.offset(y:4)))
                                    .overlay {
                                        if destination == tab.id, let moving, moving != tab.id,
                                           let from = app.docs.firstIndex(where:{$0.id == moving}),
                                           let to = app.docs.firstIndex(where:{$0 === tab}) {
                                            Capsule().fill(Brand.accent).frame(width:2,height:22)
                                                .frame(maxWidth:.infinity,alignment:to<from ? .leading:.trailing)
                                                .allowsHitTesting(false)
                                        }
                                    }
                                    .onDrag {
                                        destination = nil
                                        moving = tab.id
                                        let provider = NSItemProvider()
                                        let data = Data(tab.id.uuidString.utf8)
                                        provider.registerDataRepresentation(forTypeIdentifier:tabType.identifier,visibility:.ownProcess) { done in
                                            Task { @MainActor in done(data,nil) }
                                            return nil
                                        }
                                        return provider
                                    }
                                    .onDrop(of:[tabType],delegate:TabReorder(app:app,target:tab.id,moving:$moving,destination:$destination,reduce:reduce))
                            }
                            Color.clear.frame(width:9).id("rail-end")
                        }
                        .frame(height:height,alignment:.bottom)
                            .animation(Motion.ease(Motion.tab,reduce:reduce),value:app.active?.id)
                            .animation(Motion.ease(Motion.fold,reduce:reduce),value:app.docs.map(\.id))
                    }.onChange(of:app.active?.id,initial:true) {
                        if let id = app.active?.id { withAnimation(Motion.ease(Motion.tab,reduce:reduce)) { reveal(id,in:scroll) } }
                    }.onChange(of:app.docs.map(\.id)) {
                        if let id = app.active?.id { reveal(id,in:scroll) }
                    }.onChange(of:geo.size.width) {
                        if let id = app.active?.id { reveal(id,in:scroll) }
                    }
                }
                if overflow {
                    Menu {
                        ForEach(app.docs) { tab in
                            Button { app.activate(tab) } label: {
                                Label(app.tabTitle(tab),systemImage:app.active === tab ? "checkmark" : "doc.text")
                            }
                        }
                    } label:{ Image(systemName:"chevron.down").font(.system(size:12,weight:.semibold)).frame(width:28,height:30) }
                    .menuIndicator(.hidden).menuStyle(.button).buttonStyle(.plain).help("所有标签页").accessibilityLabel("所有标签页")
                }
                ToolButton("plus","新建标签页  ⌘T",size:30){app.newDocument()}.padding(.trailing,10)
            }.frame(height:height)
        }.frame(height:height)
    }
}

struct TabTitle: View {
    @ObservedObject var doc:Manuscript
    @ObservedObject var app:Workspace
    let indicator:Namespace.ID
    let width:CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var hover = false
    @State private var closeHover = false

    private var current:Bool { app.active === doc }
    private var ink:Color {app.prefs.color("ink",scheme)}
    private var text:Color {
        if current {return ink}
        return ink.opacity(hover ? 1 : 0.8)
    }
    private var needsDivider:Bool {
        guard !current, let i = app.docs.firstIndex(where:{$0 === doc}),i+1 < app.docs.count else {return false}
        return app.docs[i+1] !== app.active
    }
    @ViewBuilder private var layer:some View {
        if current {
            Leaf().fill(app.prefs.color("bg",scheme)).padding(.horizontal,2)
                .matchedGeometryEffect(id:"leaf",in:indicator)
        } else if hover {
            RoundedRectangle(cornerRadius:9).fill(ink.opacity(0.055)).padding(.horizontal,3).padding(.bottom,3)
        }
    }
    var body:some View {
        ZStack(alignment:.trailing) {
            Button {
                if !current {app.activate(doc)}
            } label:{
                Text(app.tabTitle(doc))
                    .font(.system(size:13,weight:current ? .semibold:.regular))
                    .foregroundStyle(text)
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                    .padding(.horizontal,25)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel(app.tabTitle(doc)+"，标签页")
                .accessibilityAddTraits(current ? .isSelected:[]).accessibilityValue(doc.saveStatus)
            if doc.hasEdits || current {
                Image(systemName:doc.needsAttention ? "exclamationmark.triangle.fill" : (doc.hasEdits ? "circle.fill" : "bookmark.fill"))
                    .font(.system(size:doc.hasEdits && !doc.needsAttention ? 7:11,weight:.medium))
                    .foregroundStyle(doc.needsAttention ? app.prefs.color("warning",scheme):Brand.accent)
                    .frame(width:28).padding(.leading,5).frame(maxWidth:.infinity,alignment:.leading)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            Button {app.close(doc)} label:{
                Image(systemName:"xmark").font(.system(size:10,weight:.semibold))
                    .foregroundStyle(text.opacity(closeHover ? 1:0.64))
                    .frame(width:18,height:18)
                    .background(closeHover ? text.opacity(0.12) : .clear,in:Circle())
                    .frame(width:26,height:30).contentShape(Rectangle())
            }.buttonStyle(.plain).help("关闭「\(app.tabTitle(doc))」").accessibilityLabel("关闭「\(app.tabTitle(doc))」")
                .padding(.trailing,5).onHover{closeHover = $0}
                .opacity(current || hover ? 1:0)
                .allowsHitTesting(current || hover)
        }
        .frame(width:width,height:35)
        .background {layer}
        .overlay(alignment:.trailing) {
            if needsDivider { Rectangle().fill(ink.opacity(0.17)).frame(width:0.75,height:16).allowsHitTesting(false) }
        }
        .contentShape(Rectangle()).onHover{hover = $0}
        .animation(Motion.ease(Motion.hover,reduce:reduce),value:hover)
        .help(doc.url.displayPath)
        .contextMenu {
            Button("关闭标签页",systemImage:"xmark"){app.close(doc)}
            Button("关闭其他标签页"){ for d in app.docs where d !== doc {app.close(d)} }
            if !app.closedTabs.isEmpty { Button("恢复关闭的标签页"){app.reopenTab()} }
            Divider()
            FileMenu(app:app,url:doc.url)
        }
    }
}
/// A hover only previews where the tab will land. Pressing Esc or dragging
/// outside the strip therefore leaves both the session and disk order intact.
struct TabReorder:DropDelegate {
    let app:Workspace
    let target:UUID
    @Binding var moving:UUID?
    @Binding var destination:UUID?
    let reduce:Bool
    func validateDrop(info:DropInfo) -> Bool { moving != nil && info.hasItemsConforming(to:[tabType]) }
    func dropEntered(info:DropInfo) { destination=target }
    func dropExited(info:DropInfo) { if destination==target {destination=nil} }
    func dropUpdated(info:DropInfo) -> DropProposal? { DropProposal(operation:.move) }
    func performDrop(info:DropInfo) -> Bool {
        defer { moving=nil; destination=nil }
        guard let moving else {return false}
        return MainActor.assumeIsolated {
            withAnimation(Motion.ease(Motion.tab,reduce:reduce)) {
                app.moveTab(moving,to:target)
            }
        }
    }
}

extension Workspace {
    @discardableResult
    func moveTab(_ id:UUID,to target:UUID) -> Bool {
        guard let start = docs.firstIndex(where:{$0.id==id}),
              let end = docs.firstIndex(where:{$0.id==target}) else { return false }
        if start != end {
            docs.move(fromOffsets:IndexSet(integer:start),toOffset:end>start ? end+1:end)
            scheduleState()
        }
        return true
    }
}
