import UniformTypeIdentifiers
import SwiftUI

/// Runs as one surface underneath the full window, including the sidebar glass.
struct WindowPaper:View {
    let prefs:Preferences
    let hasTabs:Bool
    @Environment(\.colorScheme) var scheme
    var body:some View {
        GeometryReader { proxy in
            let ink = prefs.color("ink",scheme)
            let depth = scheme == .dark ? 0.112 : 0.086
            let top = proxy.safeAreaInsets.top
            prefs.color("bg",scheme)
                .motion(Motion.appear,value:prefs.resolved(scheme))
                .overlay(alignment:.top) {
                    LinearGradient(stops:[
                        .init(color:ink.opacity(depth*0.12),location:0),
                        .init(color:ink.opacity(depth*0.68),location:0.54),
                        .init(color:ink.opacity(depth),location:1)
                    ],startPoint:.top,endPoint:.bottom)
                    .frame(height:top+Brand.tabBarHeight)
                    .opacity(hasTabs ? 1:0)
                    .motion(Motion.fold,value:hasTabs)
                }
                .ignoresSafeArea(.container,edges:.all)
        }
    }
}

struct MainWindow: View {
    @ObservedObject var app:Workspace
    @Environment(\.accessibilityReduceMotion) var reducedMotion
    private var sidebarVisible:Bool { app.sidebar && !app.focus }

    var columns: Binding<NavigationSplitViewVisibility> {
        Binding(get:{ sidebarVisible ? .all : .detailOnly },set:{ new in
            if !app.focus { app.sidebar = new != .detailOnly; app.scheduleState() }
        })
    }
    var body: some View {
        NavigationSplitView(columnVisibility:columns) {
            Sidebar(app:app).independentMotion()
        } detail: {
            ZStack {
                WindowPaper(prefs:app.prefs,hasTabs:app.showsTabs)
                    .allowsHitTesting(false)
                ZStack {
                    if let doc = app.active {
                        VStack(spacing:0) {
                            Fold(expanded:app.showsTabs) {
                                TabStrip(app:app)
                            }
                            DocumentArea(app:app,doc:doc)
                        }.independentMotion().transition(.opacity)
                    } else {
                        EmptyLibrary(app:app).transition(.opacity)
                    }
                }.motion(Motion.appear,value:app.active == nil)
            }
            .navigationTitle("")
            .navigationSubtitle("")
            .toolbar { WindowTools(app:app) }
            .toolbarBackgroundVisibility(.hidden,for:.windowToolbar)
            .overlay(alignment:.bottom) {
                ZStack {
                    if let notice = app.toast {
                        Toast(notice:notice,app:app).id(notice.id).padding(.bottom,46)
                            .transition(Motion.slide(.bottom,reduce:reducedMotion))
                    }
                }
                .motion(app.toast == nil ? Motion.dismiss : Motion.appear,value:app.toast?.id)
            }
            .overlay {
                RoundedRectangle(cornerRadius:Brand.radius).stroke(Brand.accent,style:StrokeStyle(lineWidth:3,dash:[7,5]))
                    .padding(6).opacity(app.dragging ? 1:0).allowsHitTesting(false)
                    .motion(Motion.hover,value:app.dragging)
            }
            .onDrop(of:[.fileURL],isTargeted:$app.dragging) { providers in
                let drop = DocumentDrop(app.active)
                let group = DispatchGroup()
                var files = [Int:URL]()
                for (i,provider) in providers.enumerated() {
                    group.enter()
                    _ = provider.loadObject(ofClass:URL.self) { url,_ in
                        DispatchQueue.main.async {
                            files[i] = url
                            group.leave()
                        }
                    }
                }
                group.notify(queue:.main) {
                    let urls = files.keys.sorted().compactMap{files[$0]}
                    drop.accept(urls,in:app)
                    if urls.count != providers.count {app.fail("部分拖入的文件无法读取。")}
                }
                return true
            }
            .independentMotion()
        }
        .motion(Motion.panel,value:sidebarVisible)
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth:740,minHeight:490)
        .tint(Brand.accent)
        .focusEffectDisabled()
        .preferredColorScheme(app.prefs.appearance)
        .sheet(item:$app.modal) { modal in
            DialogRouter(app:app,modal:modal)
                .focusEffectDisabled()
                .tint(Brand.accent).preferredColorScheme(app.prefs.appearance)
        }
        .onAppear { app.launch() }
        .onChange(of:app.outline) { app.scheduleState() }
        .onChange(of:app.sidebar) { app.scheduleState() }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            if app.isBooted,let doc = app.active { app.checkDisk(doc); app.rescan() }
        }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didResignActiveNotification)) { _ in
            if app.isBooted { _ = app.flushAll() }
        }
    }
}

struct Toast: View {
    let notice: Feedback
    @ObservedObject var app: Workspace
    var body: some View {
        HStack(spacing:10) {
            Image(systemName:notice.error ? "exclamationmark.triangle" : "checkmark.circle")
                .foregroundStyle(notice.error ? Color.orange : Brand.accent)
            Text(notice.text).lineLimit(3).font(.callout)
            if let action = notice.action, let name = notice.actionLabel {
                Button(name) { app.toast = nil; action() }.buttonStyle(.link)
            }
            ToolButton("xmark","关闭提示",size:22) { app.toast = nil }
        }.padding(.vertical,8).padding(.horizontal,14)
            .fixedSize(horizontal:false,vertical:true).frame(maxWidth:Brand.toastWidth)
            .glassEffect(.regular,in:.rect(cornerRadius:21)).shadow(color:.black.opacity(0.06),radius:9,y:4).padding(.horizontal,12)
    }
}

struct EmptyLibrary: View {
    @ObservedObject var app:Workspace
    @StateObject private var choice = ListChoice<String>()
    private func targets(_ paths:[String]) -> FileTargets {
        FileTargets(paths.map{URL(fileURLWithPath:$0)})
    }
    var body: some View {
        VStack(spacing:21) {
            BrandLockup(width:218)
            HStack(spacing:12) {
                Button("打开文稿",systemImage:"folder"){app.chooseFiles()}.buttonStyle(.glass)
                Button("新建文稿",systemImage:"square.and.pencil"){app.newDocument()}.buttonStyle(.glassProminent)
            }.controlSize(.large)
            if !app.recent.isEmpty {
                let paths=Array(app.recent.prefix(5))
                VStack(alignment:.leading,spacing:2) {
                    Text("最近打开").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        .padding(.leading,8).padding(.bottom,5)
                    ForEach(paths,id:\.self){ path in
                        let url = URL(fileURLWithPath:path)
                        let picked=choice.includes(path)
                        Button {
                            if choice.click(path) {app.open(url)}
                        } label: {
                            HStack {
                                Label(url.lastPathComponent,systemImage:picked ? "checkmark.circle.fill":"doc.text").lineLimit(1)
                                    .foregroundStyle(picked ? Brand.accent:Color.primary)
                                Spacer()
                                Text(url.deletingLastPathComponent().lastPathComponent).foregroundStyle(.secondary).lineLimit(1)
                            }.padding(.horizontal,8).frame(height:30)
                                .background(picked ? Brand.accent.opacity(0.115) : .clear,in:.rect(cornerRadius:Brand.radius))
                                .contentShape(Rectangle()).motion(Motion.tab,value:picked)
                        }.buttonStyle(.plain).help(url.displayPath)
                            .listRowID("recent."+url.lastPathComponent)
                            .accessibilityAddTraits(picked ? .isSelected:[])
                            .contextMenu {
                                FileSelectionMenu(app:app,targets:targets(choice.targets(path)),recent:true)
                            }
                    }
                }.frame(width:350).padding(.top,18)
                    .listKeys(choice,order:paths) {action,ids in targets(ids).perform(action,in:app)}
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
}

struct WindowTools: ToolbarContent {
    @ObservedObject var app:Workspace
    @State private var showStyle = false
    // The app bundles a standalone PDF. Keep a native, explicitly sized image
    // so the unified toolbar can draw it alongside its system symbols.
    private static let feishuIcon: NSImage? = {
        guard let url = Bundle.main.url(forResource:"FeishuLogo",withExtension:"pdf"),
              let image = NSImage(contentsOf:url), image.isValid else { return nil }
        image.size = NSSize(width:21,height:21)
        image.isTemplate = true
        return image
    }()

    var body: some ToolbarContent {
        if !app.focus {
            ToolbarItemGroup(placement:.navigation) {
                Button("后退",systemImage:"chevron.left"){app.navigate(back:true)}
                    .disabled(app.goBack.isEmpty).help("后退  ⌘[")
                Button("前进",systemImage:"chevron.right"){app.navigate(back:false)}
                    .disabled(app.goForward.isEmpty).help("前进  ⌘]")
            }
        }
        if let doc = app.active {
            ToolbarItem(placement:.navigation) {
                DocumentTitle(app:app,doc:doc)
            }.sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement:.principal) {
                ModeSelector(app:app,doc:doc)
            }
            if !app.focus {
                ToolbarItemGroup(placement:.primaryAction) {
                    Button("排版",systemImage:"textformat.size") { showStyle.toggle() }.help("渲染风格、字体与外观")
                        .popover(isPresented:$showStyle,arrowEdge:.bottom) {
                            AppearanceEditor(app:app).padding(20).frame(width:318)
                        }
                    Button {
                        app.convertToFeishu(doc)
                    } label: {
                        Label {
                            Text("转换为飞书文档")
                        } icon: {
                            if let image = Self.feishuIcon {
                                Image(nsImage:image)
                            } else {
                                Image(systemName:"paperplane")
                            }
                        }
                    }
                    .foregroundStyle(Brand.accent)
                    .disabled(app.convertingToFeishu)
                    .help(app.convertingToFeishu ? "正在转换为飞书文档…" : "将当前文稿转换为飞书文档")
                    Menu {
                        ExportMenu(app:app,doc:doc,showConversion:false)
                    } label: { Label("导出",systemImage:"square.and.arrow.up") }
                        .menuIndicator(.hidden).help("导出与复制")
                    Button("文稿大纲",systemImage:"sidebar.right") { app.showsOutline.toggle() }
                        .foregroundStyle(app.showsOutline ? Brand.accent : .primary)
                        .motion(Motion.tab,value:app.showsOutline)
                        .help("显示或隐藏大纲  ⌥⌘O")
                }
            }
            ToolbarItem(placement:.primaryAction) {
                if app.focus {
                    Button("退出专注",systemImage:"arrow.down.right.and.arrow.up.left") { app.focus = false }.help("退出专注  Esc")
                } else {
                    Menu {
                        Button("专注模式",systemImage:"arrow.up.left.and.arrow.down.right"){app.focus = true}
                        Button("查找与替换",systemImage:"text.magnifyingglass"){app.beginFind(replace:true)}
                        Button("文稿统计",systemImage:"chart.bar"){app.modal = .statistics}
                        Divider()
                        Button("保存",systemImage:"square.and.arrow.down"){app.save(doc)}
                        Button("另存为…",systemImage:"square.and.pencil"){app.saveCopy(doc)}
                        FileMenu(app:app,url:doc.url)
                        Divider()
                        Button("快捷键",systemImage:"keyboard"){app.modal = .shortcuts}
                        Button("设置…",systemImage:"gearshape"){app.modal = .preferences}
                    } label: { Label("更多",systemImage:"ellipsis") }
                    .menuIndicator(.hidden).help("更多操作")
                }
            }
        } else {
            ToolbarItemGroup(placement:.primaryAction) {
                Button("打开",systemImage:"folder"){app.chooseFiles()}
                Button("新建文稿",systemImage:"square.and.pencil"){app.newDocument()}
            }
        }
    }
}

struct DocumentTitle: View {
    @Environment(\.colorScheme) var scheme
    @ObservedObject var app:Workspace
    @ObservedObject var doc:Manuscript
    var body: some View {
        Menu {
            FileMenu(app:app,url:doc.url)
        } label: {
            HStack(spacing:5) {
                if doc.hasEdits {
                    Image(systemName:doc.needsAttention ? "exclamationmark.triangle.fill" : "circle.fill")
                        .font(.system(size:doc.needsAttention ? 11 : 7))
                        .foregroundStyle(doc.needsAttention ? app.prefs.color("warning",scheme) : Brand.accent).accessibilityLabel(doc.saveStatus)
                }
                Text(app.tabTitle(doc)).lineLimit(1).truncationMode(.middle)
                    .font(.system(size:14,weight:.semibold))
                    .contentTransition(.opacity).motion(Motion.tab,value:doc.id)
                if app.favorites.contains(doc.url.path) { Image(systemName:"star.fill").font(.caption2).foregroundStyle(Brand.accent) }
                Image(systemName:"chevron.down").font(.system(size:9,weight:.bold)).foregroundStyle(.secondary)
            }.frame(maxWidth:185,alignment:.leading)
                .motion(Motion.tab,value:app.favorites.contains(doc.url.path))
                .motion(Motion.hover,value:doc.hasEdits)
        }.buttonStyle(.plain).menuStyle(.button).menuIndicator(.hidden).help(doc.url.displayPath)
    }
}

struct ModeSelector: View {
    @ObservedObject var app:Workspace
    @ObservedObject var doc:Manuscript
    var body: some View {
        Picker("视图",selection:Binding(get:{doc.mode},set:{app.setMode($0)})) {
            ForEach(DisplayMode.allCases) { mode in
                Text(mode.title).tag(mode)
            }
        }
        .pickerStyle(.segmented).labelsHidden()
        .fixedSize().help("编辑 ⌘1　分屏 ⌘2　阅读 ⌘3")
    }
}

struct ExportMenu: View {
    @ObservedObject var app:Workspace
    @ObservedObject var doc:Manuscript
    var showConversion = true
    var body: some View {
        Button("Markdown 文件…",systemImage:"doc.plaintext"){app.saveCopy(doc,switchToCopy:false)}
        Button("HTML 网页…",systemImage:"chevron.left.forwardslash.chevron.right"){app.export(doc,as:.html)}
        Button("PDF 文档…",systemImage:"doc.richtext"){app.export(doc,as:.pdf)}
        Button("打印…",systemImage:"printer"){app.export(doc,as:.print)}
        if showConversion || doc.feishuURL != nil { Divider() }
        if showConversion {
            Button(app.convertingToFeishu ? "正在转换为飞书文档…" : "转换为飞书文档",systemImage:"doc.badge.arrow.up") {
                app.convertToFeishu(doc)
            }.disabled(app.convertingToFeishu)
        }
        if let url = doc.feishuURL {
            Button("打开上次转换的文档",systemImage:"arrow.up.forward.app"){app.openFeishu(url)}
            Button("复制飞书文档链接",systemImage:"link"){app.copy(url.absoluteString,message:"已复制飞书文档链接")}
        }
        Divider()
        Button("复制 Markdown",systemImage:"doc.on.doc"){app.copy(doc.text)}
        Button("复制富文本",systemImage:"doc.on.clipboard"){app.export(doc,as:.rich)}
    }
}
