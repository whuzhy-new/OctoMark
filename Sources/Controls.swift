import SwiftUI

struct StatusBar:View {
    @ObservedObject var app:Workspace
    @ObservedObject var doc:Manuscript
    @Environment(\.colorScheme) var scheme
    var status:String {doc.saveStatus}
    var body:some View {
        VStack(spacing:0) {
            Rectangle().fill(app.prefs.color("border",scheme)).frame(height:0.5)
            HStack(spacing:14) {
                Button {
                    if doc.conflict { app.showConflict(doc) }
                    else if doc.dirty { app.save(doc) }
                    else { app.reveal(doc.url) }
                } label: {
                    HStack(spacing:5) {
                        Image(systemName:doc.conflict || doc.problem != nil ? "exclamationmark.triangle" : doc.dirty ? "pencil.circle" : "checkmark.circle")
                        Text(status).contentTransition(.opacity)
                            .motion(Motion.tab,value:status)
                    }
                }.buttonStyle(.plain).help(doc.dirty ? "保存到原文件  ⌘S" : doc.url.displayPath)
                Button { app.modal = .statistics } label: {
                    HStack(spacing:14) {
                        Text(doc.selectionCount>0 && doc.mode != .read ? "已选 \(doc.selectionCount) 字符" : "\(doc.index.words) 字")
                        if doc.mode != .split { Text("约 \(doc.index.minutes) 分钟") }
                    }
                }.buttonStyle(.plain).help("文稿统计")
                if doc.loading || app.exporting || app.convertingToFeishu {
                    ProgressView().controlSize(.mini)
                        .help(app.convertingToFeishu ? "正在转换为飞书文档" : "正在处理文稿")
                }
                Spacer(minLength:1)
                if doc.mode == .read, let styles = doc.readingStyles {
                    HStack(spacing:5) {
                        if styles.contains("code") {
                            Text("正在编辑代码")
                        } else {
                            Text("正在编辑")
                            ToolButton("bold","粗体  ⌘B",active:styles.contains("strong"),size:24){app.format(.bold)}
                            ToolButton("italic","斜体  ⌘I",active:styles.contains("em"),size:24){app.format(.italic)}
                        }
                        ToolButton("checkmark","结束编辑  Esc",size:24){doc.reader?.invoke("window.paperAPI.endEdit()")}
                    }.transition(.opacity)
                } else if doc.mode != .read {
                    Text(doc.cursorLocation).help("行与列")
                    if doc.mode == .split {
                        ToolButton("link","同步滚动",active:app.prefs.syncScroll,size:24) { app.prefs.syncScroll.toggle() }
                    } else { Text(doc.format.name) }
                } else {
                    Text("\(Int((doc.progress*100).rounded()))%").monospacedDigit()
                    ProgressView(value:doc.progress).frame(width:62).controlSize(.small).accessibilityLabel("阅读进度")
                }
                ToolButton("arrow.up.left.and.arrow.down.right","专注模式  ⇧⌘F",size:24) { app.focus = true }
            }.font(.system(size:11.5)).lineLimit(1)
                .motion(Motion.tab,value:doc.mode)
                .motion(Motion.tab,value:doc.readingStyles != nil)
                .motion(Motion.hover,value:doc.loading || app.exporting || app.convertingToFeishu)
                .foregroundStyle(app.prefs.color("muted",scheme)).padding(.horizontal,18).frame(height:33)
        }
    }
}

// Both the pinned bar and the selection popover use this command list.
// Width changes placement only, so a compact menu never loses an action.
private struct FormatControl: Identifiable {
    let id:String
    let title:String
    let style:String?
    let width:CGFloat
    let enabled:Bool
    let perform:()->Void
    init(_ icon:String,_ title:String,_ width:CGFloat = 0,style:String? = nil,
         enabled:Bool = true,perform:@escaping ()->Void) {
        self.id = icon
        self.title = title
        self.style = style
        self.width = width
        self.enabled = enabled
        self.perform = perform
    }
}

struct TableCommands:View {
    let app:Workspace
    private func item(_ title:String,_ id:String)->some View {
        Button(title){app.tableAction(id)}
    }
    var body:some View {
        Menu("编辑表格",systemImage:"tablecells") {
            item("在上方插入行","row-above")
            item("在下方插入行","row-below")
            item("在左侧插入列","col-left")
            item("在右侧插入列","col-right")
            Divider()
            Menu("行") {
                item("向上移动","row-up")
                item("向下移动","row-down")
                item("创建行副本","row-duplicate")
                item("清空行","row-clear")
                item("删除行","row-delete")
            }
            Menu("列") {
                item("向左移动","col-prev")
                item("向右移动","col-next")
                item("创建列副本","col-duplicate")
                item("清空列","col-clear")
                item("删除列","col-delete")
            }
            Menu("列对齐") {
                item("默认","align-default")
                item("左对齐","align-left")
                item("居中对齐","align-center")
                item("右对齐","align-right")
            }
            item("清空单元格","cell-clear")
            Divider()
            Button("删除表格",role:.destructive){app.tableAction("delete-table")}
        }
    }
}

struct FormattingBar: View {
    @ObservedObject var app:Workspace
    @ObservedObject var doc:Manuscript
    static let height:CGFloat = 55

    private var groups:[[FormatControl]] {
        [
            [
                .init("arrow.uturn.backward","撤销  ⌘Z",enabled:doc.undo.canUndo){doc.undo.undo()},
                .init("arrow.uturn.forward","重做  ⇧⌘Z",640,enabled:doc.undo.canRedo){doc.undo.redo()}
            ],[
                .init("bold","粗体  ⌘B",style:"strong"){app.format(.bold)},
                .init("italic","斜体  ⌘I",style:"em"){app.format(.italic)},
                .init("strikethrough","删除线",640,style:"s"){app.format(.strike)},
                .init("highlighter","高亮",640,style:"mark"){app.format(.highlight)}
            ],[
                .init("list.bullet","无序列表",330){app.format(.list)},
                .init("list.number","有序列表",640){app.format(.ordered)},
                .init("checklist","任务列表  ⇧⌘L",405){app.format(.task)},
                .init("text.quote","引用",405){app.format(.quote)}
            ],[
                .init("chevron.left.forwardslash.chevron.right","行内代码  ⌘E",330){app.format(.code)},
                .init("link","插入链接  ⇧⌘K",265){app.askLink()},
                .init("photo","插入图片",780){app.pickImage(doc)},
                .init("tablecells","插入表格",780){app.modal = .table}
            ]
        ]
    }
    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let sections = groups
            let hidden = sections.flatMap{$0}.filter{$0.width > width}
            GlassEffectContainer(spacing:10) {
                HStack(spacing:2) {
                    ForEach(sections.indices,id:\.self) { index in
                        let items = sections[index].filter{$0.width <= width}
                        if !items.isEmpty {
                            if index > 0 && (index != 3 || width >= 640) { divider }
                            if index == 1 { headings }
                            ForEach(items) { item in
                                let marked = item.style.map{doc.readingStyles?.contains($0) == true} ?? false
                                ToolButton(item.id,item.title,active:marked,perform:item.perform)
                                    .disabled(!item.enabled)
                            }
                        }
                    }
                    more(hidden)
                }
                .padding(.horizontal,12).padding(.vertical,4)
                .glassEffect(.regular,in:.capsule)
                .motion(Motion.tab,value:hidden.map(\.id))
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity)
        }.frame(height:Self.height)
    }
    private var headings:some View {
        Menu {
            Button("正文"){app.format(.heading(0))}
            Divider()
            ForEach(1...6,id:\.self) { n in
                Button("标题 \(n)"){app.format(.heading(n))}
            }
        } label: {
            HStack(spacing:4) {
                Text("H").font(.system(size:16,weight:.semibold))
                Image(systemName:"chevron.down").font(.system(size:9,weight:.medium))
            }.frame(width:37,height:28).contentShape(Rectangle())
        }.buttonStyle(.plain).menuStyle(.button).menuIndicator(.hidden).accessibilityLabel("标题").help("标题")
    }
    private func more(_ hidden:[FormatControl])->some View {
        Menu {
            ForEach(hidden) { item in
                Button(item.title,systemImage:item.id,action:item.perform).disabled(!item.enabled)
            }
            TableCommands(app:app)
            Button("代码块",systemImage:"chevron.left.forwardslash.chevron.right"){app.format(.codeBlock)}
            Button("数学公式",systemImage:"function"){app.format(.math)}
            Button("分隔线",systemImage:"minus"){app.format(.rule)}
            Divider()
            Toggle("语法高亮",isOn:$app.prefs.highlightSource)
            Toggle("等宽源码",isOn:$app.prefs.useMonoSource)
            Toggle("聚焦当前段落",isOn:$app.prefs.paragraphFocus)
        } label: { Image(systemName:"ellipsis").frame(width:30,height:28).contentShape(Rectangle()) }
        .buttonStyle(.plain).menuStyle(.button).menuIndicator(.hidden).accessibilityLabel("更多格式").help("更多格式")
    }
    private var divider: some View { Divider().frame(height:17).padding(.horizontal,5) }
}

/// The reader supplies a viewport rect in CSS points. Only placement differs
/// from the source editor. Never cover selected lines if either side is free.
struct SelectionFormattingBar: View {
    @ObservedObject var app:Workspace
    @ObservedObject var doc:Manuscript
    var body:some View {
        GeometryReader { geo in
            if let rect = doc.readingAnchor, doc.mode == .read, app.active === doc {
                let half = FormattingBar.height/2
                let width = min(780,max(0,geo.size.width-16))
                let x = min(geo.size.width-8-width/2,max(width/2+8,rect.midX))
                let top = rect.minY-half
                let bottom = rect.maxY+half
                let above = top >= half*3 || bottom > geo.size.height-half && rect.minY > geo.size.height-rect.maxY
                let y = min(geo.size.height-half,max(half,above ? top : bottom))
                FormattingBar(app:app,doc:doc)
                    .frame(width:width)
                    .position(x:x,y:y)
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(doc.readingAnchor != nil)
        .motion(Motion.hover,value:doc.readingAnchor != nil)
    }
}

// A rounded macOS field draws its own AppKit focus ring. Keep the native
// editor and use a single inset stroke for both idle and focused states.
private struct PaperField:ViewModifier {
    let focus:FocusState<Bool>.Binding
    @Environment(\.controlSize) private var size
    func body(content:Content) -> some View {
        let large = size == .large
        let shape = RoundedRectangle(cornerRadius:large ? Brand.radius : Brand.smallRadius,style:.continuous)
        content
            .textFieldStyle(.plain)
            .focused(focus)
            .padding(.horizontal,large ? 10 : 7)
            .frame(minHeight:large ? 32 : 24)
            .background {
                shape.fill(Color(nsColor:.textBackgroundColor).opacity(0.84))
                    .onTapGesture { focus.wrappedValue = true }
            }
            .overlay {
                shape.strokeBorder(focus.wrappedValue ? Brand.accent : Brand.muted.opacity(0.3),lineWidth:1)
                    .allowsHitTesting(false)
            }
            .motion(Motion.hover,value:focus.wrappedValue)
    }
}

extension View {
    func paperField(_ focus:FocusState<Bool>.Binding) -> some View {
        modifier(PaperField(focus:focus))
    }
}

struct FindBar:View {
    @ObservedObject var app:Workspace
    @ObservedObject var doc:Manuscript
    @FocusState var focus:Bool
    @FocusState private var replaceFocus:Bool
    var body:some View {
        VStack(spacing:0) {
            HStack {
                ToolButton("chevron.right",doc.replaceShown ? "收起替换" : "展开替换",active:doc.replaceShown,size:24,disclosure:true) {
                    doc.replaceShown.toggle()
                }
                TextField("查找",text:$doc.query).paperField($focus)
                    .onSubmit{app.find(1)}
                    .onChange(of:doc.query){app.find(0)}
                Text(doc.query.isEmpty ? "" : doc.resultText).font(.caption.monospacedDigit()).foregroundStyle(Brand.muted).lineLimit(1)
                Button("Aa"){doc.matchCase.toggle();app.find(0)}.buttonStyle(.plain).fontWeight(.semibold)
                    .foregroundStyle(doc.matchCase ? Brand.accent : Brand.muted).help("区分大小写")
                    .motion(Motion.tab,value:doc.matchCase)
                ToolButton("chevron.up","上一处  ⇧⌘G",size:25){app.find(-1)}
                ToolButton("chevron.down","下一处  ⌘G",size:25){app.find(1)}
                ToolButton("xmark","结束查找  Esc",size:25){app.endFind()}
            }
            Fold(expanded:doc.replaceShown) {
                HStack {
                    TextField("替换为",text:$doc.replacement).paperField($replaceFocus)
                    Group {
                        Button("替换"){app.replaceFound(all:false)}
                        Button("全部替换"){app.replaceFound(all:true)}
                    }.disabled(doc.query.isEmpty || doc.resultText.isEmpty || doc.resultText=="0 / 0")
                }.padding(.leading,32).padding(.top,7)
            }
        }
        .padding(.horizontal,16).padding(.vertical,8)
        .background(.bar)
        .onAppear {
            guard doc.findShown,app.active === doc else {return}
            focus = true
            app.find(0)
        }
        .onReceive(NotificationCenter.default.publisher(for:.focusFind)) { _ in
            if doc.findShown && app.active === doc { focus = true }
        }
        .onExitCommand { app.endFind() }
    }
}

struct AppearanceEditor:View {
    @ObservedObject var app:Workspace
    var galleryChanged:(Bool) -> Void = { _ in }
    @State private var gallery = false
    @FocusState private var styleFocused:Bool

    var body:some View {
        PageSwap(key:gallery) {
            if gallery {
                StyleGallery(preferences:$app.prefs) {
                    gallery = false
                    styleFocused = true
                }
            } else { controls }
        }
        .frame(height:348,alignment:.top)
        .focusEffectDisabled()
        .onChange(of:gallery,initial:true) { _,active in galleryChanged(active) }
        #if OCTOMARK_QA
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name("OctoMark.QA.styles"))) { _ in gallery = true }
        #endif
    }

    private var controls: some View {
        VStack(alignment:.leading,spacing:Brand.gutter) {
            Text("纸张").font(.system(size:Brand.helpSize,weight:.medium)).foregroundStyle(Brand.muted)
            HStack(spacing:9) {
                ForEach(Paper.allCases) { paper in
                    let selected = app.prefs.paper == paper
                    let use = paper == .auto ? Paper.light : paper
                    let palette = Brand.palette[use.rawValue]!
                    Button { app.prefs.paper = paper } label: {
                        VStack(spacing:6) {
                            Group {
                                if paper == .auto { Image(systemName:paper.symbol).font(.system(size:19)) }
                                else { Text("文").font(.system(size:17,weight:.medium)) }
                            }
                            .foregroundStyle(Color(nsColor:Brand.rgb(palette["ink"]!)))
                            .frame(maxWidth:.infinity).frame(height:41)
                            .background(Color(nsColor:Brand.rgb(palette["bg"]!)),in:RoundedRectangle(cornerRadius:8))
                            .overlay(RoundedRectangle(cornerRadius:8).stroke(selected ? Brand.accent : Color.secondary.opacity(0.35),lineWidth:selected ? 2 : 0.5))
                            Text(paper.title).font(.caption).foregroundStyle(selected ? Brand.accent : Brand.muted)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                        .motion(Motion.tab,value:selected)
                }
            }
            Button { gallery = true } label: {
                HStack(spacing:Brand.gap) {
                    Text("渲染风格")
                    Spacer()
                    Text(app.prefs.renderStyle.title).foregroundStyle(Brand.accent)
                    Image(systemName:"chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Brand.muted)
                }.frame(height:Brand.controlSize).contentShape(Rectangle())
                    .background(styleFocused ? Brand.muted.opacity(0.09) : .clear,
                                in:.rect(cornerRadius:Brand.smallRadius))
            }
            .buttonStyle(.plain).focusable(true,interactions:.edit).focused($styleFocused)
            .onKeyPress(.return) { gallery = true; return .handled }
            .accessibilityLabel("渲染风格").accessibilityValue(app.prefs.renderStyle.title)
            HStack {
                Text("正文字体")
                Spacer()
                Picker("正文字体",selection:$app.prefs.readingTypeface) {
                    Text("跟随风格").tag(nil as Typeface?)
                    ForEach(Typeface.allCases){Text($0.title).tag(Optional($0))}
                }.labelsHidden().fixedSize()
            }
            HStack {
                Text("字号")
                Spacer()
                Text("\(Int(app.prefs.fontSize)) pt").monospacedDigit()
                Stepper("字号",value:$app.prefs.fontSize,in:12...30,step:1).labelsHidden()
            }
            HStack { Text("行距"); Slider(value:$app.prefs.leading,in:1.4...2.4,step:0.05); Text(app.prefs.leading.formatted(.number.precision(.fractionLength(2)))).monospacedDigit() }
            HStack { Text("行宽"); Slider(value:$app.prefs.measure,in:520...1080,step:20); Text("\(Int(app.prefs.measure))").monospacedDigit() }
            Button("恢复默认排版"){
                let defaults = Preferences()
                app.prefs.renderStyleID = defaults.renderStyleID
                app.prefs.readingTypeface = defaults.readingTypeface
                app.prefs.paper = defaults.paper
                app.prefs.measure = defaults.measure
                app.prefs.leading = defaults.leading
                app.prefs.fontSize = defaults.fontSize
            }.buttonStyle(.plain).foregroundStyle(Brand.accent)
        }
    }
}
