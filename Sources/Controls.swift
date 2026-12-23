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
                        Text(status)
                    }
                }.buttonStyle(.plain).help(doc.dirty ? "保存到原文件  ⌘S" : doc.url.displayPath)
                Button { app.modal = .statistics } label: {
                    HStack(spacing:14) {
                        Text(doc.selectionCount>0 && doc.mode != .read ? "已选 \(doc.selectionCount) 字符" : "\(doc.index.words) 字")
                        if doc.mode != .split { Text("约 \(doc.index.minutes) 分钟") }
                    }
                }.buttonStyle(.plain).help("文稿统计")
                if doc.loading || app.exporting { ProgressView().controlSize(.mini) }
                Spacer(minLength:1)
                if doc.mode != .read {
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
                .foregroundStyle(app.prefs.color("muted",scheme)).padding(.horizontal,18).frame(height:33)
        }
    }
}

struct FormattingBar: View {
    @ObservedObject var app:Workspace
    @ObservedObject var doc:Manuscript
    var body: some View {
        GeometryReader { geo in
            let small = geo.size.width < 640
            let medium = geo.size.width < 780
            GlassEffectContainer(spacing:10) {
                HStack(spacing:2) {
                    ToolButton("arrow.uturn.backward","撤销  ⌘Z"){doc.undo.undo()}.disabled(!doc.undo.canUndo)
                    if !small {
                        ToolButton("arrow.uturn.forward","重做  ⇧⌘Z"){doc.undo.redo()}.disabled(!doc.undo.canRedo)
                    }
                    divider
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
                    ToolButton("bold","粗体  ⌘B"){app.format(.bold)}
                    ToolButton("italic","斜体  ⌘I"){app.format(.italic)}
                    if !small {
                        ToolButton("strikethrough","删除线"){app.format(.strike)}
                        ToolButton("highlighter","高亮"){app.format(.highlight)}
                    }
                    divider
                    ToolButton("list.bullet","无序列表"){app.format(.list)}
                    if !small { ToolButton("list.number","有序列表"){app.format(.ordered)} }
                    ToolButton("checklist","任务列表  ⇧⌘L"){app.format(.task)}
                    ToolButton("text.quote","引用"){app.format(.quote)}
                    if !small { divider }
                    ToolButton("chevron.left.forwardslash.chevron.right","行内代码  ⌘E"){app.format(.code)}
                    ToolButton("link","插入链接  ⇧⌘K"){app.askLink()}
                    if !medium {
                        ToolButton("photo","插入图片"){app.pickImage(doc)}
                        ToolButton("tablecells","插入表格"){app.modal = .table}
                    }
                    Menu {
                        if small {
                            Button("重做",systemImage:"arrow.uturn.forward"){doc.undo.redo()}.disabled(!doc.undo.canRedo)
                            Button("删除线",systemImage:"strikethrough"){app.format(.strike)}
                            Button("高亮",systemImage:"highlighter"){app.format(.highlight)}
                            Button("有序列表",systemImage:"list.number"){app.format(.ordered)}
                        }
                        if medium {
                            Button("插入图片…",systemImage:"photo"){app.pickImage(doc)}
                            Button("插入表格…",systemImage:"tablecells"){app.modal = .table}
                        }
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
                .padding(.horizontal,12).padding(.vertical,4)
                .glassEffect(.regular,in:.capsule)
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity)
        }.frame(height:55)
    }
    var divider: some View { Divider().frame(height:17).padding(.horizontal,5) }
}

struct FindBar:View {
    @ObservedObject var app:Workspace
    @ObservedObject var doc:Manuscript
    @FocusState var focus:Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body:some View {
        VStack(spacing:7) {
            HStack {
                ToolButton(doc.replaceShown ? "chevron.down" : "chevron.right","展开替换",active:doc.replaceShown,size:24) {
                    if doc.mode == .read { app.setMode(.edit) }
                    doc.replaceShown.toggle()
                }
                TextField("查找",text:$doc.query).focused($focus)
                    .textFieldStyle(.roundedBorder).onSubmit{app.find(1)}
                    .onChange(of:doc.query){app.find(0)}
                Text(doc.query.isEmpty ? "" : doc.resultText).font(.caption.monospacedDigit()).foregroundStyle(Brand.muted).lineLimit(1)
                Button("Aa"){doc.matchCase.toggle();app.find(0)}.buttonStyle(.plain).fontWeight(.semibold)
                    .foregroundStyle(doc.matchCase ? Brand.accent : Brand.muted).help("区分大小写")
                ToolButton("chevron.up","上一处  ⇧⌘G",size:25){app.find(-1)}
                ToolButton("chevron.down","下一处  ⌘G",size:25){app.find(1)}
                ToolButton("xmark","结束查找  Esc",size:25){app.endFind()}
            }
            if doc.replaceShown {
                HStack {
                    TextField("替换为",text:$doc.replacement).textFieldStyle(.roundedBorder)
                    Group {
                        Button("替换"){doc.editor?.replace(all:false)}
                        Button("全部替换"){doc.editor?.replace(all:true)}
                    }.disabled(doc.query.isEmpty || doc.resultText.isEmpty || doc.resultText=="0 / 0")
                }.padding(.leading,32).expandable(reduce)
            }
        }
        .padding(.horizontal,16).padding(.vertical,8)
        .background(.bar)
        .onAppear { focus = true;app.find(0) }
        .onReceive(NotificationCenter.default.publisher(for:.focusFind)) { _ in focus = true }
        .onExitCommand { app.endFind() }
    }
}

struct AppearanceEditor:View {
    @ObservedObject var app:Workspace
    var body:some View {
        VStack(alignment:.leading,spacing:17) {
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
                }
            }
            HStack {
                Text("正文字体")
                Spacer()
                Picker("正文字体",selection:$app.prefs.typeface) { ForEach(Typeface.allCases){Text($0.title).tag($0)} }.labelsHidden().fixedSize()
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
                app.prefs.typeface = defaults.typeface
                app.prefs.paper = defaults.paper
                app.prefs.measure = defaults.measure
                app.prefs.leading = defaults.leading
                app.prefs.fontSize = defaults.fontSize
            }.buttonStyle(.plain).foregroundStyle(Brand.accent)
        }
    }
}
