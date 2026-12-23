import SwiftUI

struct DocumentArea: View {
    @ObservedObject var app:Workspace
    @ObservedObject var doc:Manuscript
    @Environment(\.colorScheme) var scheme
    @Environment(\.accessibilityReduceMotion) var reduce
    var body: some View {
        VStack(spacing:0) {
            if doc.conflict || doc.problem != nil { warning }
            if doc.findShown { FindBar(app:app,doc:doc).expandable(reduce) }
            GeometryReader { geo in
                let compact = geo.size.width < (doc.mode == .split ? 950 : 788)
                let inset = app.outline && !app.focus && !compact
                HStack(spacing:0) {
                    VStack(spacing:0) {
                        if doc.mode != .read && !app.focus && app.showFormatting {
                            FormattingBar(app:app,doc:doc).expandable(reduce)
                        }
                        DocumentPanes(app:app,doc:doc)
                    }
                    if inset {
                        OutlineView(app:app,doc:doc)
                            .frame(width:geo.size.width > 1200 ? 218 : 194)
                            .transition(Motion.slide(.trailing,reduce:reduce))
                    }
                }.overlay(alignment:.trailing) {
                    if app.floatingOutline && compact && !app.focus {
                        ZStack(alignment:.trailing) {
                            Color.black.opacity(0.028).contentShape(Rectangle()).onTapGesture { app.floatingOutline = false }
                            OutlineView(app:app,doc:doc,overlay:true)
                                .frame(width:238).frame(maxHeight:460)
                                .glassEffect(.regular,in:.rect(cornerRadius:20)).shadow(color:.black.opacity(0.085),radius:12,y:4)
                                .padding(14).transition(Motion.slide(.trailing,reduce:reduce))
                        }.transition(.opacity)
                    }
                }
                .onChange(of:compact,initial:true) {
                    if app.compactOutline != compact {
                        app.compactOutline = compact
                        app.floatingOutline = false
                    }
                }
                .animation(Motion.ease(Motion.panel,reduce:reduce),value:app.floatingOutline)
                .animation(Motion.ease(Motion.panel,reduce:reduce),value:app.outline)
                .animation(Motion.ease(Motion.fold,reduce:reduce),value:app.showFormatting)
            }
            if app.prefs.showStatus && !app.focus { StatusBar(app:app,doc:doc) }
        }
        .animation(Motion.ease(Motion.fold,reduce:reduce),value:doc.findShown)
        .animation(Motion.ease(Motion.fold,reduce:reduce),value:doc.replaceShown)
        .animation(Motion.ease(Motion.panel,reduce:reduce),value:app.focus)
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
            HStack(spacing:0) {
                if doc.mode != .read {
                    Editor(doc:doc,app:app)
                        .frame(width:max(0,source)).clipped()
                        .transition(reduce ? .identity : .opacity)
                }
                if split { Color.clear.frame(width:1) }
                if doc.mode != .edit {
                    ZStack {
                        Reader(doc:doc,app:app)
                        if doc.renderFailed {
                            app.prefs.color("bg",scheme)
                            ContentUnavailableView {
                                Label("未能完成排版",systemImage:"doc.text.magnifyingglass")
                            } description: { Text("原文仍保留在编辑器中。") } actions: {
                                Button("重新排版"){doc.reader?.retry()}
                                Button("查看原文"){app.setMode(.edit)}
                            }
                        } else if doc.loading && doc.reader?.hasPresented != true {
                            ProgressView().controlSize(.small).accessibilityLabel("正在排版")
                                .transition(.opacity)
                        }
                    }.frame(width:max(0,preview)).clipped()
                        .transition(reduce ? .identity : .opacity)
                }
            }
            .frame(width:total,height:geometry.size.height,alignment:.leading)
            .overlay(alignment:.leading) {
                if split {
                    Rectangle().fill(dividerHover || start != nil ? Brand.accent.opacity(0.66) : app.prefs.color("border",scheme))
                        .frame(width:dividerHover || start != nil ? 2:1)
                        .frame(width:11).contentShape(Rectangle())
                        .onHover { inside in
                            dividerHover = inside
                            if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                        }
                        .onDisappear { if dividerHover { NSCursor.pop();dividerHover = false } }
                        .onTapGesture(count:2) { change(0.5,width:w) }
                        .gesture(DragGesture(minimumDistance:2,coordinateSpace:.global)
                            .onChanged { drag in
                                if start == nil { start = ratio }
                                change((start ?? ratio)+drag.translation.width/max(1,w),width:w)
                            }.onEnded { _ in start = nil })
                        .accessibilityElement().accessibilityLabel("分屏分隔线")
                        .accessibilityValue("编辑区占 \(Int((ratio*100).rounded()))%")
                        .accessibilityAdjustableAction { direction in
                            change(ratio + (direction == .increment ? 0.05 : -0.05),width:w)
                        }
                        .offset(x:source-5)
                        .help("拖动调整比例，连按两次还原等宽")
                }
            }.clipped().animation(Motion.ease(Motion.appear,reduce:reduce),value:doc.mode)
        }
    }
}

struct OutlineView:View {
    @ObservedObject var app:Workspace
    @ObservedObject var doc:Manuscript
    var overlay = false
    @Environment(\.colorScheme) var scheme
    @State private var hovering:Int?
    @State private var mode = 0
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduce
    private func tab(_ name:String,_ index:Int) -> some View {
        let current = mode == index
        return Button(name) {mode=index}
            .buttonStyle(.plain)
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
            HStack(spacing:14) {
                tab("大纲",0)
                tab("任务",1)
                Spacer()
                if overlay { ToolButton("xmark","关闭大纲",size:24){app.floatingOutline = false} }
            }
            .animation(Motion.ease(Motion.tab,reduce:reduce),value:mode)
            .font(.system(size:13)).padding(.leading,13).padding(.trailing,6)
            if mode == 0 {
                if doc.index.headings.isEmpty {
                    Text("文稿中还没有标题").font(.callout).foregroundStyle(Brand.muted).padding(.horizontal,12)
                }
                ScrollViewReader { proxy in
                    let selected = doc.index.headings.last(where:{$0.line <= doc.visibleLine})?.line ?? doc.index.headings.first?.line
                    let depth = doc.index.headings.map(\.level).min() ?? 1
                    ScrollView {
                        LazyVStack(alignment:.leading,spacing:0) {
                            ForEach(doc.index.headings) { h in
                                let active = selected == h.line
                                Button {
                                    doc.jump(line:h.line,select:true)
                                    if overlay { app.floatingOutline = false }
                                } label: {
                                    HStack(spacing:11) {
                                        Rectangle().fill(active ? Brand.accent : Brand.line).frame(width:active ? 2 : 1)
                                        Text(h.title).font(.system(size:13,weight:active ? .medium:.regular))
                                            .foregroundStyle(active ? Brand.accent : app.prefs.color("muted",scheme))
                                            .lineLimit(2).multilineTextAlignment(.leading)
                                            .padding(.vertical,7).padding(.leading,CGFloat(h.level-depth)*10).padding(.trailing,4)
                                        Spacer(minLength:0)
                                    }.fixedSize(horizontal:false,vertical:true)
                                        .background(hovering == h.line ? Color.primary.opacity(0.04):.clear,in:.rect(cornerRadius:5))
                                        .contentShape(Rectangle())
                                }.buttonStyle(.plain).help(h.title).id(h.line)
                                    .onHover { on in hovering = on ? h.line : nil }
                                    .accessibilityAddTraits(active ? .isSelected : [])
                            }
                        }
                    }.onChange(of:selected) { if let selected { proxy.scrollTo(selected) } }
                }
            } else { TaskList(doc:doc,app:app,overlay:overlay) }
            Spacer(minLength:0)
        }.padding(.leading,overlay ? 16 : 10).padding(.trailing,18)
            .padding(.top,overlay ? 18 : 46).padding(.bottom,20)
    }
}

struct TaskList: View {
    @ObservedObject var doc:Manuscript
    @ObservedObject var app:Workspace
    var overlay:Bool
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            if doc.index.taskTotal == 0 {
                Text("文稿中还没有任务").font(.callout).foregroundStyle(Brand.muted)
            } else {
                ProgressView(value:Double(doc.index.taskDone),total:Double(doc.index.taskTotal))
                Text("已完成 \(doc.index.taskDone) / \(doc.index.taskTotal)").font(.caption).foregroundStyle(Brand.muted)
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:12) {
                        ForEach(doc.index.tasks) { task in
                            HStack(alignment:.firstTextBaseline,spacing:7) {
                                Toggle("完成",isOn:Binding(get:{task.done},set:{app.toggleTask(line:task.line,checked:$0)}))
                                    .toggleStyle(.checkbox).labelsHidden()
                                Button {
                                    doc.jump(line:task.line,select:true)
                                    if overlay { app.floatingOutline = false }
                                } label: { Text(task.name).strikethrough(task.done).lineLimit(3).multilineTextAlignment(.leading) }
                                .buttonStyle(.plain)
                                Spacer(minLength:1)
                            }
                        }
                    }.padding(.vertical,4)
                }
            }
        }.padding(.leading,12)
    }
}
