import SwiftUI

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


private struct RailItem:Identifiable {
    let id:UUID
    let tab:Manuscript?
    let group:TabGroup<UUID>?
    let start:CGFloat
    let width:CGFloat
    func contains(_ x:CGFloat) -> Bool {x>=start && x<start+width}
}
private struct TabDrag {
    var source:UUID
    var batch:[UUID]
    var delta:CGFloat
    var target:UUID?
    var edge:TabLanding
    var outside:Bool = false
    func includes(_ item:RailItem) -> Bool {batch.contains(item.id) || source==item.group?.id}
}

struct TabStrip: View {
    @ObservedObject var app:Workspace
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Namespace private var indicator
    @Environment(\.colorScheme) private var scheme
    @GestureState private var drag:DragGesture.Value?
    @State private var monitor:Any?
    @State private var cancelled=false
    @State private var draft:GroupDraft?
    @StateObject private var choice = ListChoice<UUID>()
    private let height = Brand.tabBarHeight
    private func reveal(in proxy:ScrollViewProxy) {
        guard let id=app.active?.id else {return}
        if let group=app.group(of:id),group.folded {proxy.scrollTo(group.id)}
        else if app.docs.first?.id==id {proxy.scrollTo("rail-start",anchor:.leading)}
        else if app.docs.last?.id==id {proxy.scrollTo("rail-end",anchor:.trailing)}
        else {proxy.scrollTo(id)}
    }


    private func items(width:CGFloat) -> [RailItem] {
        var start:CGFloat=9
        var entries=[RailItem]()
        for tab in app.docs {
            let group=app.group(of:tab.id)
            if let group,group.members.first==tab.id {
                entries.append(RailItem(id:group.id,tab:nil,group:group,start:start,width:group.labelWidth))
                start+=group.labelWidth
            }
            if group?.folded==true {continue}
            entries.append(RailItem(id:tab.id,tab:tab,group:group,start:start,width:width))
            start+=width
        }
        return entries
    }

    private func preview(_ value:DragGesture.Value?,in entries:[RailItem],viewport:CGFloat) -> TabDrag? {
        guard let value,!cancelled,let first=entries.first,let last=entries.last,
              let source=entries.first(where:{$0.contains(value.startLocation.x)}) else {return nil}
        let p=value.location
        let batch=source.tab == nil ? [source.id] : choice.targets(source.id)
        let end=last.start+last.width
        guard p.y >= -12,p.y<=height+12,p.x>=0,p.x<=max(viewport,end+9) else {return nil}
        // Empty rail after the last chip is also a drop target. Dragging past
        // your own group’s last tab is distinct from sorting inside it.
        if p.x>=end,let group=source.group,source.tab != nil,group.id==last.group?.id {
            return TabDrag(source:source.id,batch:batch,delta:value.translation.width,target:last.id,edge:.after,outside:true)
        }
        let hit=entries.first(where:{$0.contains(p.x)}) ?? (p.x < first.start ? first:last)
        let isGroup=source.tab == nil
        let edge=TabLanding.at((p.x-hit.start)/hit.width,acceptsMember:!isGroup && hit.group != nil)
        var to=hit.id
        if isGroup,let group=hit.group {
            to=edge == .before || group.folded ? group.id : group.members.last ?? group.id
        }
        let own=batch.contains(hit.id) || (isGroup && source.id==hit.group?.id)
        return TabDrag(source:source.id,batch:batch,delta:value.translation.width,target:own ? nil:to,edge:edge)
    }

    private func dragGesture(_ entries:[RailItem],viewport:CGFloat) -> some Gesture {
        DragGesture(minimumDistance:4,coordinateSpace:.named("tab-rail"))
            .updating($drag){ value,state,transaction in
                transaction.animation=nil
                state=value
            }
            .onEnded { value in
                guard let move=preview(value,in:entries,viewport:viewport),let target=move.target else {return}
                if move.outside {app.removeFromGroups(move.batch)}
                else {app.placeTab(move.source,relativeTo:target,at:move.edge,selection:move.batch)}
            }
    }
    private func trackEscape(_ dragging:Bool) {
        if let monitor {NSEvent.removeMonitor(monitor);self.monitor=nil}
        cancelled=false
        if dragging {
            monitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown) { event in
                guard event.keyCode==53 else {return event}
                cancelled=true
                return nil
            }
        }
    }
    @ViewBuilder private func cell(_ item:RailItem,move:TabDrag?) -> some View {
        let targeted=move?.target==item.id
        let moving=move?.includes(item)==true
        let color=item.group?.color ?? Brand.accent
        Group {
            if let tab=item.tab {
                TabTitle(doc:tab,app:app,indicator:indicator,width:item.width,draft:$draft,choice:choice)
                    .overlay(alignment:.bottom) {
                        if let group=item.group {
                            Rectangle().fill(group.color).frame(height:2.5).allowsHitTesting(false)
                        }
                    }
            } else if let group=item.group {
                GroupTitle(app:app,group:group,draft:$draft)
            }
        }
        .frame(width:item.width,height:35)
        .contentShape(Rectangle())
        .background {
            if moving {RoundedRectangle(cornerRadius:9).fill(app.prefs.color("bg",scheme)).shadow(color:.black.opacity(0.16),radius:4,y:1)}
        }
        .overlay {
            if targeted,let move {
                if move.edge == .inside {
                    RoundedRectangle(cornerRadius:8).fill(color.opacity(0.12))
                        .stroke(color,lineWidth:1.5).padding(2)
                        .allowsHitTesting(false)
                } else {
                    Capsule().fill(color).frame(width:3,height:25)
                        .frame(maxWidth:.infinity,alignment:move.edge == .before ? .leading:.trailing)
                        .allowsHitTesting(false)
                }
            }
        }
        .opacity(moving ? 0.73:1)
        .offset(x:moving ? move?.delta ?? 0:0)
        .zIndex(moving ? 3 : (targeted ? 2 : (item.tab === app.active ? 1:0)))
        .transition(reduce ? .identity:.opacity.combined(with:.offset(y:4)))
    }
    private func act(_ action:ListAction,_ ids:[UUID]) -> Bool {
        let selected = Set(ids)
        let tabs = app.docs.filter {selected.contains($0.id)}
        switch action {
        case .close: app.closeTabs(selected)
        case .open,.space:
            if let target=tabs.first(where:{$0.id == choice.value.lead}) ?? tabs.first {
                choice.clear()
                app.activate(target)
            }
        default: return FileTargets(tabs.map(\.url)).perform(action,in:app)
        }
        return true
    }
    var body:some View {
        GeometryReader { geo in
            let hidden=app.tabGroups.filter(\.folded).reduce(0){$0+$1.members.count}
            let labels=app.tabGroups.reduce(CGFloat.zero){$0+$1.labelWidth}
            let n=CGFloat(max(0,app.docs.count-hidden))
            let overflow=n*150+labels>geo.size.width-61
            let reserve:CGFloat=overflow ? 88:60
            let width=max(150,min(220,floor((geo.size.width-reserve-labels)/max(1,n))))
            let entries=items(width:width)
            let viewport=geo.size.width-reserve+20
            let move=preview(drag,in:entries,viewport:viewport)
            HStack(alignment:.center,spacing:0) {
                ScrollViewReader { scroll in
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack(alignment:.bottom,spacing:0) {
                            Color.clear.frame(width:9).id("rail-start")
                            ForEach(entries) { item in
                                cell(item,move:move).id(item.id)
                            }
                            Color.clear.frame(width:9).id("rail-end")
                        }.frame(height:height,alignment:.bottom)
                            .coordinateSpace(name:"tab-rail")
                            .highPriorityGesture(dragGesture(entries,viewport:viewport))
                            .onChange(of:drag != nil) {trackEscape(drag != nil)}
                            .onDisappear {trackEscape(false)}
                            .motion(Motion.tab,value:app.active?.id)
                            .motion(Motion.fold,value:app.docs.map(\.id))
                            .motion(Motion.fold,value:app.tabGroups)
                    }
                    .listKeys(choice,order:entries.compactMap{$0.tab?.id},horizontal:true,action:act)
                    .onChange(of:choice.value.lead) { _,id in
                        if overflow,let id {scroll.scrollTo(id)}
                    }
                    .onChange(of:app.active?.id,initial:true) {
                        if choice.value.lead != app.active?.id {choice.clear()}
                        withAnimation(Motion.ease(Motion.tab,reduce:reduce)) {reveal(in:scroll)}
                    }
                    .onChange(of:move?.target) {
                        if overflow,let target=move?.target {scroll.scrollTo(target)}
                    }
                    .onChange(of:app.docs.map(\.id)) {reveal(in:scroll)}
                    .onChange(of:app.tabGroups) {reveal(in:scroll)}
                    .onChange(of:geo.size.width) {reveal(in:scroll)}
                }
                if overflow {
                    Menu {
                        ForEach(app.docs) { tab in
                            Button {app.activate(tab)} label:{
                                let title=(app.group(of:tab.id).map{$0.name+"  ·  "} ?? "")+app.tabTitle(tab)
                                Label(title,systemImage:app.active===tab ? "checkmark":"doc.text")
                            }
                        }
                    } label:{ Image(systemName:"chevron.down").font(.system(size:12,weight:.semibold)).frame(width:28,height:30) }
                    .menuIndicator(.hidden).menuStyle(.button).buttonStyle(.plain).help("所有标签页").accessibilityLabel("所有标签页")
                }
                ToolButton("plus","新建标签页  ⌘T",size:30){app.newDocument()}.padding(.trailing,10)
            }.frame(height:height)
                .motion(Motion.tab,value:overflow)
        }.frame(height:height)
            .popover(item:$draft,arrowEdge:.bottom) { value in
                GroupEditor(app:app,draft:value).focusEffectDisabled()
            }
    }
}

struct TabTitle: View {
    @ObservedObject var doc:Manuscript
    @ObservedObject var app:Workspace
    let indicator:Namespace.ID
    let width:CGFloat
    @Binding var draft:GroupDraft?
    @ObservedObject var choice:ListChoice<UUID>
    @Environment(\.colorScheme) private var scheme
    @State private var hover = false
    @State private var closeHover = false

    private var current:Bool { app.active === doc }
    private var picked:Bool {choice.includes(doc.id,fallback:current)}
    private var showPick:Bool {picked && (!current || choice.value.members.count>1)}
    private var ink:Color {app.prefs.color("ink",scheme)}
    private var text:Color {
        if showPick {return Brand.accent}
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
        }
        if showPick || (hover && !current) {
            RoundedRectangle(cornerRadius:9).fill(showPick ? Brand.accent.opacity(0.125) : ink.opacity(0.055))
                .padding(.horizontal,current ? 5:3).padding(.vertical,3)
        }
    }
    var body:some View {
        ZStack(alignment:.trailing) {
            Button {
                if choice.click(doc.id,current:app.active?.id), !current {app.activate(doc)}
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
                .listRowID("tab."+doc.id.uuidString)
                .accessibilityAddTraits(picked ? .isSelected:[]).accessibilityValue(doc.saveStatus)
            if doc.hasEdits || current || showPick {
                Image(systemName:doc.needsAttention ? "exclamationmark.triangle.fill" : (doc.hasEdits ? "circle.fill" : showPick ? "checkmark.circle.fill" : "bookmark.fill"))
                    .font(.system(size:doc.hasEdits && !doc.needsAttention ? 7:11,weight:.medium))
                    .foregroundStyle(doc.needsAttention ? app.prefs.color("warning",scheme):Brand.accent)
                    .frame(width:28).padding(.leading,5).frame(maxWidth:.infinity,alignment:.leading)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            Button {
                if !choice.selectIfModified(doc.id,current:app.active?.id) {app.close(doc)}
            } label:{
                Image(systemName:"xmark").font(.system(size:10,weight:.semibold))
                    .foregroundStyle(text.opacity(closeHover ? 1:0.64))
                    .frame(width:18,height:18)
                    .background(closeHover ? text.opacity(0.12) : .clear,in:Circle())
                    .frame(width:26,height:30).contentShape(Rectangle())
            }.buttonStyle(.plain).help("关闭「\(app.tabTitle(doc))」").accessibilityLabel("关闭「\(app.tabTitle(doc))」")
                .listRowID("tab.close."+doc.id.uuidString)
                .padding(.trailing,5).onHover{closeHover = $0}
                .opacity(current || hover ? 1:0)
                .allowsHitTesting(current || hover)
                .motion(Motion.hover,value:closeHover)
        }
        .frame(width:width,height:35)
        .background {layer}
        .overlay(alignment:.trailing) {
            if needsDivider { Rectangle().fill(ink.opacity(0.17)).frame(width:0.75,height:16).allowsHitTesting(false) }
        }
        .contentShape(Rectangle()).onHover{hover = $0}
        .motion(Motion.hover,value:hover)
        .motion(Motion.hover,value:showPick)
        .motion(Motion.hover,value:doc.hasEdits)
        .motion(Motion.hover,value:doc.needsAttention)
        .help(doc.url.displayPath)
        .contextMenu {
            let ids=choice.targets(doc.id)
            let selected=Set(ids)
            GroupMenu(app:app,id:doc.id,tabs:ids,draft:$draft)
            Divider()
            Button(ids.count>1 ? "关闭所选的 \(ids.count) 个标签页":"关闭标签页",systemImage:"xmark"){
                app.closeTabs(selected)
            }
            Button("关闭其他标签页"){app.closeTabs(Set(app.docs.map(\.id)).subtracting(selected))}
                .disabled(selected.count==app.docs.count)
            if !app.closedTabs.isEmpty { Button("恢复关闭的标签页"){app.reopenTab()} }
            Divider()
            if ids.count>1 {
                FileSelectionMenu(app:app,targets:FileTargets(app.docs.filter{selected.contains($0.id)}.map(\.url)),allowOpen:false)
            } else {FileMenu(app:app,url:doc.url)}
        }
    }
}
