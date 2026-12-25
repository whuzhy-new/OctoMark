import SwiftUI

struct DocumentArea: View {
    @ObservedObject var app:Workspace
    @ObservedObject var doc:Manuscript
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        VStack(spacing:0) {
            Fold(expanded:doc.needsAttention) { warning }
            Fold(expanded:doc.findShown) { FindBar(app:app,doc:doc).id(doc.id) }
            GeometryReader { geo in
                let compact = geo.size.width < (doc.mode == .split ? 950 : 788)
                let inset = app.outline && !app.focus && !compact
                let floating = app.floatingOutline && compact && !app.focus
                HStack(spacing:0) {
                    VStack(spacing:0) {
                        Fold(expanded:doc.mode != .read && !app.focus && app.showFormatting) {
                            FormattingBar(app:app,doc:doc)
                        }
                        PageSwap(key:doc.id,duration:Motion.tab) {
                            DocumentPanes(app:app,doc:doc)
                        }
                    }
                    Fold(expanded:inset,axis:.horizontal) {
                        OutlineView(app:app,doc:doc)
                            .frame(width:geo.size.width > 1200 ? 218 : 194)
                    }
                }
                .overlay(alignment:.trailing) {
                    ZStack(alignment:.trailing) {
                        if floating {
                            Color.black.opacity(0.028).contentShape(Rectangle())
                                .onTapGesture { app.floatingOutline = false }
                                .transition(.opacity)
                            OutlineView(app:app,doc:doc,overlay:true)
                                .frame(width:238).frame(maxHeight:460)
                                .glassEffect(.regular,in:.rect(cornerRadius:20)).shadow(color:.black.opacity(0.085),radius:12,y:4)
                                .padding(14).independentMotion()
                                .transition(Motion.slide(.trailing,reduce:reduce))
                        }
                    }
                    .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.trailing)
                    .allowsHitTesting(floating)
                    .motion(Motion.panel,value:floating)
                }
                .clipped()
                .onChange(of:compact,initial:true) {
                    if app.compactOutline != compact {
                        app.compactOutline = compact
                        app.floatingOutline = false
                    }
                }
            }
            Fold(expanded:app.prefs.showStatus && !app.focus) { StatusBar(app:app,doc:doc) }
        }
        .task(id:doc.id) {
            // AppKit can resign the previous tab’s find field after the next
            // editor takes focus. Check again once the outgoing views are gone.
            guard doc.mode != .read, !doc.findShown else { return }
            try? await Task.sleep(for:.seconds(Motion.fold))
            guard !Task.isCancelled, app.active === doc, app.modal == nil, !doc.findShown,
                  let editor = doc.editor, let window = editor.view.window,
                  window.firstResponder === window else { return }
            editor.focus()
        }
    }
    private var warning:some View {
        HStack {
            Label(doc.conflict ? "磁盘文件已更改或移走，当前内容已保留。" : "未保存。"+(doc.problem ?? ""),systemImage:"exclamationmark.triangle")
                .lineLimit(2)
            Spacer()
            if doc.conflict {
                Button("查看冲突"){ app.showConflict(doc) }
            } else { Button(doc.draftIssue == nil ? "重试写回原文件" : "重试保存草稿"){ app.retrySave(doc) } }
            Button("另存为…"){ app.saveCopy(doc) }
        }.font(.callout).padding(.horizontal,16).padding(.vertical,8).background(Color.orange.opacity(0.12))
    }
}

/// AppKit-backed views otherwise adopt the final SwiftUI frame immediately.
/// Interpolate the viewport, keeping text input and WebKit updates unanimated.
private struct PaneWidth:ViewModifier, Animatable {
    var width:CGFloat
    let edge:Alignment
    var animatableData:CGFloat {
        get {width}
        set {width = newValue}
    }
    func body(content:Content) -> some View {
        content.frame(width:max(0,width)).clipped()
            .frame(maxWidth:.infinity,alignment:edge)
            .independentMotion()
    }
}

/// Keep each editor alive on split transitions and size both panes from the same geometry.
struct DocumentPanes:View {
    @ObservedObject var app:Workspace
    @ObservedObject var doc:Manuscript
    @Environment(\.colorScheme) var scheme
    @Environment(\.accessibilityReduceMotion) var reduce
    @State private var fraction:CGFloat?
    @State private var start:CGFloat?
    @State private var dividerHover = false
    private func adjusted(_ candidate:CGFloat, width:CGFloat)->CGFloat {
        let minimum = min(0.5,max(0.24,205/max(1,width)))
        return min(1-minimum,max(minimum,candidate))
    }
    private func change(_ f:CGFloat,width:CGFloat) {
        let value = adjusted(f,width:width)
        fraction = value
        app.splitFraction = value
    }
    var body:some View {
        GeometryReader { geometry in
            let total = max(0,geometry.size.width)
            let w = max(0,total-1)
            let ratio = adjusted(fraction ?? app.splitFraction,width:w)
            let split = doc.mode == .split
            let source = split ? round(w*ratio) : total
            let preview = split ? w-source : total
            // Keep both surfaces pinned to their respective edges during a mode change.
            // An outgoing editor must not push the reader outside the window.
            ZStack {
                if doc.mode != .read {
                    Editor(doc:doc,app:app)
                        .modifier(PaneWidth(width:source,edge:.leading))
                        .transition(reduce ? .identity : .opacity)
                }
                if doc.mode != .edit {
                    Reader(doc:doc,app:app)
                        .overlay { readerFeedback }
                        .overlay { SelectionFormattingBar(app:app,doc:doc) }
                        .modifier(PaneWidth(width:preview,edge:.trailing))
                        .transition(reduce ? .identity : .opacity)
                }
            }
            .frame(width:total,height:geometry.size.height,alignment:.leading)
            .overlay(alignment:.leading) {
                if split {
                    Rectangle().fill(dividerHover || start != nil ? Brand.accent.opacity(0.66) : app.prefs.color("border",scheme))
                        .frame(width:dividerHover || start != nil ? 2:1)
                        .motion(Motion.hover,value:dividerHover || start != nil)
                        .frame(width:11).contentShape(Rectangle())
                        .onHover { inside in
                            dividerHover = inside
                            if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                        }
                        .onDisappear { if dividerHover { NSCursor.pop();dividerHover = false } }
                        .onTapGesture(count:2) { adjust(0.5,width:w) }
                        .gesture(DragGesture(minimumDistance:2,coordinateSpace:.global)
                            .onChanged { drag in
                                if start == nil { start = ratio }
                                change((start ?? ratio)+drag.translation.width/max(1,w),width:w)
                            }.onEnded { _ in start = nil })
                        .accessibilityElement().accessibilityLabel("分屏分隔线")
                        .accessibilityValue("编辑区占 \(Int((ratio*100).rounded()))%")
                        .accessibilityAdjustableAction { direction in
                            adjust(ratio + (direction == .increment ? 0.05 : -0.05),width:w)
                        }
                        .offset(x:source-5)
                        .transition(.opacity)
                        .help("拖动调整比例，连按两次还原等宽")
                }
            }.clipped().motion(Motion.appear,value:doc.mode)
        }
    }
    private func adjust(_ ratio:CGFloat,width:CGFloat) {
        withAnimation(Motion.ease(Motion.fold,reduce:reduce)) { change(ratio,width:width) }
    }

    private var readerFeedback:some View {
        let waiting = doc.loading && doc.reader?.hasPresented != true
        return ZStack {
            if doc.renderFailed {
                app.prefs.color("bg",scheme)
                ContentUnavailableView {
                    Label("未能完成排版",systemImage:"doc.text.magnifyingglass")
                } description: { Text("原文仍保留在编辑器中。") } actions: {
                    Button("重新排版"){doc.reader?.retry()}
                    Button("查看原文"){app.setMode(.edit)}
                }
            } else if waiting {
                ProgressView().controlSize(.small).accessibilityLabel("正在排版")
            }
        }
        .motion(Motion.appear,value:doc.renderFailed)
        .motion(Motion.hover,value:waiting)
        .independentMotion()
    }
}

struct OutlineView:View {
    @ObservedObject var app:Workspace
    @ObservedObject var doc:Manuscript
    var overlay = false
    @Environment(\.colorScheme) var scheme
    @State private var hovering:Int?
    @StateObject private var choice = ListChoice<String>()
    private struct Page:Hashable { let doc:UUID; let mode:Int }
    @State private var mode = 0
    @Namespace private var selection
    private func tab(_ name:String,_ index:Int) -> some View {
        let current = mode == index
        return Button(name) {mode=index}
            .buttonStyle(.plain)
            .listRowID("outline.mode.\(index)")
            .foregroundStyle(current ? app.prefs.color("ink",scheme) : app.prefs.color("muted",scheme))
            .fontWeight(current ? .semibold:.regular)
            .frame(height:24).contentShape(Rectangle())
            .overlay(alignment:.bottom) {
                if current {
                    Capsule().fill(Brand.accent).frame(height:2).offset(y:2)
                        .matchedGeometryEffect(id:"outline-tab",in:selection)
                }
            }
            .accessibilityAddTraits(current ? .isSelected:[])
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:0) {
                HStack(spacing:12) {
                    tab("大纲",0)
                    tab("任务",1)
                }.fixedSize(horizontal:true,vertical:false)
                Spacer(minLength:4)
                HStack(spacing:2) {
                    if mode==0 && doc.index.outline.contains(where:\.hasChildren) {
                        let collapsed = doc.index.outline.contains { $0.hasChildren && doc.foldedHeadings.contains($0.id) }
                        ToolButton(collapsed ? "rectangle.expand.vertical" : "rectangle.compress.vertical",
                                   collapsed ? "全部展开" : "全部折叠",size:23) {
                            doc.foldedHeadings = collapsed ? [] : Set(doc.index.outline.filter(\.hasChildren).map(\.id))
                        }
                    }
                    ToolButton(overlay ? "xmark":"chevron.right.2","收起大纲",size:23){app.showsOutline=false}
                }
            }
            .motion(Motion.tab,value:mode)
            .font(.system(size:13)).padding(.leading,13).padding(.trailing,6)
            PageSwap(key:Page(doc:doc.id,mode:mode)) {
                if mode == 0 {
                    VStack(alignment:.leading,spacing:14) { headings }
                } else { TaskList(doc:doc,app:app,overlay:overlay) }
            }.frame(maxWidth:.infinity,alignment:.leading)
            Spacer(minLength:0)
        }.padding(.leading,overlay ? 16 : 10).padding(.trailing,18)
            .padding(.top,overlay ? 18 : 46).padding(.bottom,20)
            .onChange(of:Page(doc:doc.id,mode:mode)) {choice.clear()}
    }
    private func jump(_ line:Int) {
        doc.jump(line:line,select:true)
        if overlay {app.floatingOutline=false}
    }
    private func copy(_ ids:[String]) {
        guard !ids.isEmpty else {return}
        if let value=DocumentIndex.make(doc.text).sections(Set(ids),in:doc.text) {
            app.copy(value,message:ids.count==1 ? "已复制本节及其子章节" : "已复制所选章节")
        } else { app.notify("标题已更改，请重新选择") }
    }
    private func act(_ action:ListAction,_ ids:[String]) -> Bool {
        switch action {
        case .copy: copy(ids)
        case .open,.space:
            if let id=choice.target,let entry=doc.index.outline.first(where:{$0.id==id}) {jump(entry.heading.line)}
        default: return false
        }
        return true
    }
    @ViewBuilder private var headings:some View {
        if doc.index.headings.isEmpty {
            Text("文稿中还没有标题").font(.callout).foregroundStyle(Brand.muted).padding(.horizontal,12)
        }
        ScrollViewReader { proxy in
            let entries=doc.index.visibleOutline(folded:doc.foldedHeadings)
            let current=entries.last(where:{$0.heading.line<=doc.visibleLine})?.id ?? entries.first?.id
            ScrollView {
                LazyVStack(alignment:.leading,spacing:2) {
                    ForEach(entries) { entry in
                        headingRow(entry,current:current).id(entry.id).transition(.opacity)
                    }
                }.motion(Motion.fold,value:doc.foldedHeadings)
            }.listKeys(choice,order:entries.map(\.id),action:act)
                .onChange(of:choice.value.lead) { _,id in if let id {proxy.scrollTo(id)} }
                .onChange(of:current,initial:true) { if !choice.value.engaged,let current {proxy.scrollTo(current)} }
        }
    }
    private func headingRow(_ entry:OutlineEntry,current:String?) -> some View {
        let h=entry.heading, folded=doc.foldedHeadings.contains(entry.id)
        let hover=hovering==h.line
        let active=choice.includes(entry.id,fallback:current==entry.id)
        return HStack(spacing:0) {
            if entry.hasChildren {
                Button {
                    guard !choice.selectIfModified(entry.id,current:current) else {return}
                    if folded {doc.foldedHeadings.remove(entry.id)}
                    else {doc.foldedHeadings.insert(entry.id)}
                } label:{
                    Image(systemName:"chevron.right").font(.system(size:10,weight:.semibold))
                        .disclosureRotation(!folded).frame(width:22,height:29).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel((folded ? "展开" : "折叠")+h.title)
                    .help(folded ? "展开子标题" : "折叠子标题")
            } else { Color.clear.frame(width:22,height:1) }
            Button {
                if choice.click(entry.id,current:current) {jump(h.line)}
            } label:{
                Text(h.title).font(.system(size:13,weight:active ? .semibold : .regular))
                    .lineLimit(2).multilineTextAlignment(.leading)
                    .fixedSize(horizontal:false,vertical:true).padding(.vertical,7)
                    .frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help(h.title).accessibilityAddTraits(active ? .isSelected:[])
                .listRowID("outline.line.\(h.line)")
            if active && choice.value.members.count>1 {
                Image(systemName:"checkmark").font(.caption.weight(.semibold)).allowsHitTesting(false)
            }
        }
        .padding(.leading,CGFloat(entry.parents.count)*10).padding(.trailing,6)
        .foregroundStyle(active ? Brand.accent : app.prefs.color(hover ? "ink":"muted",scheme))
        .background(active ? Brand.accent.opacity(0.10) : hover ? Color.primary.opacity(0.05):.clear,
                    in:.rect(cornerRadius:7))
        .contentShape(Rectangle())
        .onHover { hovering=$0 ? h.line:nil }
        .motion(Motion.hover,value:hover).motion(Motion.tab,value:active)
        .contextMenu {
            let ids=choice.targets(entry.id)
            Button(ids.count>1 ? "复制所选章节的 Markdown":"复制本节 Markdown",systemImage:"doc.on.doc") {copy(ids)}
        }
    }
}

struct TaskList: View {
    @ObservedObject var doc:Manuscript
    @ObservedObject var app:Workspace
    var overlay:Bool
    @StateObject private var choice = ListChoice<Int>()

    private func jump(_ line:Int) {
        doc.jump(line:line,select:true)
        if overlay { app.floatingOutline = false }
    }
    private func copy(_ ids:[Int]) {
        guard !ids.isEmpty else {return}
        if let value=DocumentIndex.make(doc.text).taskSource(Set(ids),in:doc.text) {
            app.copy(value,message:"已复制 \(ids.count) 个任务")
        } else {app.notify("任务已更改，请重新选择")}
    }
    private func act(_ action:ListAction,_ ids:[Int]) -> Bool {
        switch action {
        case .open:
            if let line=choice.target {jump(line)}
        case .space:
            let lines=Set(ids)
            let needsCheck=doc.index.tasks.contains {lines.contains($0.line) && !$0.done}
            if app.active === doc {app.toggleTasks(lines:lines,checked:needsCheck)}
        case .copy: copy(ids)
        default: return false
        }
        return true
    }

    private func row(_ task:DocumentIndex.TaskItem) -> some View {
        let picked=choice.includes(task.id)
        return HStack(alignment:.firstTextBaseline,spacing:7) {
            Toggle("完成",isOn:Binding(get:{task.done},set:{checked in
                if !choice.selectIfModified(task.id),app.active === doc {
                    app.toggleTasks(lines:Set(choice.targets(task.id)),checked:checked)
                }
            }))
                .toggleStyle(.checkbox).labelsHidden()
                .accessibilityLabel(task.name)
                .listRowID("task.check.\(task.id)")
            Button {
                if choice.click(task.id) {jump(task.line)}
            } label: {
                Text(task.name).strikethrough(task.done).lineLimit(3).multilineTextAlignment(.leading)
                    .foregroundStyle(picked ? Brand.accent : task.done ? Brand.muted:Color.primary)
                    .frame(maxWidth:.infinity,alignment:.leading)
                    .padding(.vertical,5).contentShape(Rectangle())
            }
            .buttonStyle(.plain).motion(Motion.tab,value:task.done)
            .accessibilityAddTraits(picked ? .isSelected:[])
            .listRowID("task.line.\(task.id)")
        }
        .padding(.horizontal,6).frame(minHeight:29)
        .background(picked ? Brand.accent.opacity(0.115) : .clear,in:.rect(cornerRadius:7))
        .motion(Motion.tab,value:picked)
        .contextMenu {
            let ids=choice.targets(task.id)
            Button("标记为已完成",systemImage:"checkmark.square") {
                if app.active === doc {app.toggleTasks(lines:Set(ids),checked:true)}
            }
            Button("标记为未完成",systemImage:"square") {
                if app.active === doc {app.toggleTasks(lines:Set(ids),checked:false)}
            }
            Divider()
            Button("复制任务 Markdown",systemImage:"doc.on.doc") {copy(ids)}
        }
    }

    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            if doc.index.taskTotal == 0 {
                Text("文稿中还没有任务").font(.callout).foregroundStyle(Brand.muted)
            } else {
                ProgressView(value:Double(doc.index.taskDone),total:Double(doc.index.taskTotal))
                    .motion(Motion.tab,value:doc.index.taskDone)
                Text("已完成 \(doc.index.taskDone) / \(doc.index.taskTotal)").font(.caption).foregroundStyle(Brand.muted)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment:.leading,spacing:2) {
                            ForEach(doc.index.tasks) { task in row(task).id(task.id) }
                        }.padding(.vertical,4)
                    }
                    .listKeys(choice,order:doc.index.tasks.map(\.id),action:act)
                    .onChange(of:choice.value.lead) { _,id in if let id {proxy.scrollTo(id)} }
                    .onChange(of:doc.id) {choice.clear()}
                }
            }
        }.padding(.leading,12)
    }
}
