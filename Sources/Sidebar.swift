import SwiftUI

struct ToolButton: View {
    let icon: String
    let name: String
    let active: Bool
    let size: CGFloat
    let disclosure: Bool
    let perform: () -> Void
    @State private var hovered = false
    @FocusState private var focused:Bool
    @Environment(\.isEnabled) var enabled
    init(_ icon:String,_ name:String,active:Bool = false,size:CGFloat = Brand.controlSize,disclosure:Bool = false,perform:@escaping ()->Void) {
        self.icon = icon
        self.name = name
        self.active = active
        self.size = size
        self.disclosure = disclosure
        self.perform = perform
    }
    var body: some View {
        Button(action:perform) {
            Image(systemName:icon)
                .disclosureRotation(disclosure && active)
                .font(.system(size:Brand.textSize,weight:.medium))
                .frame(width:size,height:size)
                .foregroundStyle(active ? Brand.accent : Color.primary)
                .background(focused ? Brand.muted.opacity(0.16) : active ? Brand.accent.opacity(0.12) : (hovered && enabled ? Color.primary.opacity(0.075) : .clear),in:RoundedRectangle(cornerRadius:Brand.smallRadius))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focused($focused).opacity(enabled ? 1 : 0.38)
        .help(name).accessibilityLabel(name).onHover { hovered = $0 }
        .motion(Motion.hover,value:hovered)
        .motion(Motion.tab,value:active)
        .motion(Motion.hover,value:enabled)
    }
}
struct BrandLockup: View {
    @Environment(\.colorScheme) var scheme
    var width:CGFloat = 148
    var body: some View {
        if let url = Bundle.main.url(forResource:scheme == .dark ? "WordmarkDark" : "Wordmark",withExtension:"png"),
           let img = NSImage(contentsOf:url) {
            Image(nsImage:img).resizable().interpolation(.high).scaledToFit().frame(width:width)
                .accessibilityLabel("OctoMark")
        } else {
            Label("OctoMark",systemImage:"book.fill").font(.title2.bold())
        }
    }
}
struct Sidebar: View {
    @ObservedObject var app: Workspace
    @Environment(\.colorScheme) var scheme
    @StateObject private var choice = ListChoice<SidebarRow>()
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:0) {
                BrandLockup(width:151)
                Spacer(minLength:0)
                ToolButton("square.and.pencil","新建文稿  ⌘N") { app.newDocument() }
            }
            .padding(.leading,6).padding(.trailing,12).padding(.bottom,14)
            Button { app.modal = .search } label: {
                HStack(spacing:8) {
                    Image(systemName:"magnifyingglass").fontWeight(.medium)
                    Text("搜索文稿")
                    Spacer()
                    Text("⌘K").font(.system(size:12,weight:.medium)).tracking(1)
                }
                .font(.system(size:13)).foregroundStyle(Brand.muted)
                .padding(.horizontal,10).frame(height:33)
                .background(Color.primary.opacity(scheme == .dark ? 0.09 : 0.055),in:RoundedRectangle(cornerRadius:Brand.radius))
                .contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.horizontal,15).padding(.bottom,13)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment:.leading,spacing:2) {
                        SidebarGroup(icon:"clock",title:"最近打开",expanded:$app.showRecent) {
                            links(Array(app.recent.prefix(8)),section:.recent,empty:"暂无最近文稿")
                        }
                        SidebarGroup(icon:"star",title:"星标文稿",expanded:$app.showStars) {
                            links(app.favorites,section:.stars,empty:"还没有星标文稿")
                        }
                        ForEach(app.roots) { root in
                            section(root)
                        }
                        if let first = app.directoryProblems.first {
                            Button { app.rescan() } label: {
                                Label("部分目录未读取，重试",systemImage:"arrow.clockwise")
                                    .font(.caption).padding(8)
                            }.buttonStyle(.plain).help(first)
                        }
                        Spacer(minLength:12)
                    }.padding(.horizontal,10).environmentObject(choice)
                }.scrollIndicators(.automatic)
                .listKeys(choice,order:app.sidebarRows) { action,rows in
                    FileTargets(rows.map(\.url)).perform(action,in:app)
                }
                .onChange(of:choice.value.lead) { _,row in if let row {proxy.scrollTo(row)} }
                .onChange(of:app.active?.id) {
                    if app.active?.url.path != choice.value.lead?.path {choice.clear()}
                }
                .onChange(of:app.sidebar && !app.focus) { if !app.sidebar || app.focus {choice.clear()} }
            }
            HStack(spacing:8) {
                Button { app.chooseFiles() } label: {
                    Label("打开",systemImage:"folder").font(.system(size:13,weight:.medium))
                        .padding(.horizontal,6).frame(height:30).contentShape(Rectangle())
                }.buttonStyle(.plain).help("打开文稿或文件夹  ⌘O")
                Spacer()
                ToolButton("command","命令面板  ⇧⌘P"){ app.modal = .commands }
                ToolButton("gearshape","设置  ⌘,"){ app.modal = .preferences }
            }.padding(.horizontal,13).padding(.vertical,12)
        }
        .padding(.top,6)
        .background {
            GeometryReader { geo in
                // The native glass diffuses the same colour behind the brand row.
                let ink = app.prefs.color("ink",scheme)
                let depth = scheme == .dark ? 0.084 : 0.052
                let showing = app.showsTabs
                Color.clear.overlay(alignment:.top) {
                    LinearGradient(stops:[
                        .init(color:ink.opacity(0),location:0),
                        .init(color:ink.opacity(depth*0.66),location:0.54),
                        .init(color:ink.opacity(depth),location:1)
                    ],startPoint:.top,endPoint:.bottom)
                    .frame(height:geo.safeAreaInsets.top+Brand.tabBarHeight)
                    .opacity(showing ? 1:0)
                    .motion(Motion.fold,value:showing)
                }.ignoresSafeArea(.container,edges:.top)
            }.allowsHitTesting(false)
        }
        .navigationSplitViewColumnWidth(min:212,ideal:Brand.sidebarWidth,max:366)
        .toolbar { ToolbarItem(placement:.automatic) { EmptyView() } }
    }

    private func links(_ paths:[String],section:SidebarRow.Section,empty:String) -> some View {
        VStack(alignment:.leading,spacing:2) {
            ForEach(paths,id:\.self) { path in
                FileLink(app:app,row:SidebarRow(section:section,path:path),indent:1)
            }
            if paths.isEmpty { smallHint(empty) }
        }.motion(Motion.tab,value:paths)
    }

    func smallHint(_ value:String) -> some View {
        Text(value).foregroundStyle(Brand.muted).font(.caption).padding(.leading,38).padding(.vertical,5)
    }
    @ViewBuilder func section(_ root:FileNode) -> some View {
        let managed = root.url == app.library.files
        let collapsed = app.collapsed.contains(root.id)
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:2) {
                Button { app.toggleCollapsed(root.id) } label: {
                    HStack(spacing:5) {
                        Text(managed ? "我的文稿" : root.url.lastPathComponent)
                            .lineLimit(1).truncationMode(.middle)
                        Image(systemName:"chevron.right").disclosureRotation(!collapsed).font(.system(size:9,weight:.bold))
                        Spacer(minLength:2)
                    }.font(.system(size:Brand.helpSize,weight:.semibold)).foregroundStyle(Brand.muted).contentShape(Rectangle())
                }.buttonStyle(.plain)
                ZStack { if app.busy { ProgressView().controlSize(.mini) } }.motion(Motion.hover,value:app.busy)
                ToolButton("folder.badge.plus","新建文件夹",size:25) { app.askNewFolder(in:root.url) }
                ToolButton("plus","新建文稿",size:25) { app.newDocument(root.url) }
            }
            .padding(.leading,10).padding(.trailing,2).padding(.top,17).padding(.bottom,5)
            .contextMenu {
                Button("刷新",systemImage:"arrow.clockwise"){ app.rescan() }
                Button("在 Finder 中显示",systemImage:"folder"){ app.reveal(root.url) }
                if !managed { Button("移出侧栏",systemImage:"sidebar.left"){ app.detach(root.url) } }
            }
            Fold(expanded:!collapsed) {
                VStack(alignment:.leading,spacing:2) {
                    if let children = root.children, !children.isEmpty {
                        ForEach(children) { item in TreeRow(app:app,item:item,depth:0,section:.tree(root.id)) }
                    } else if !app.busy { smallHint("没有 Markdown 文稿") }
                }.padding(.top,2)
            }
        }
    }
}

struct SidebarGroup<Content: View>: View {
    var icon:String
    var title:String
    @Binding var expanded:Bool
    @ViewBuilder var content:()->Content
    @State private var hover = false
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            Button { expanded.toggle() } label: {
                HStack(spacing:10) {
                    Image(systemName:icon).frame(width:18)
                    Text(title)
                    Spacer()
                    Image(systemName:"chevron.right").disclosureRotation(expanded).font(.system(size:10,weight:.medium)).foregroundStyle(Brand.muted)
                }.font(.system(size:Brand.textSize)).padding(.horizontal,10).frame(height:Brand.rowHeight)
                    .background(hover ? Color.primary.opacity(0.05) : .clear,in:RoundedRectangle(cornerRadius:Brand.radius))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { hover = $0 }
                .motion(Motion.hover,value:hover)
            Fold(expanded:expanded) { content().padding(.top,2) }
        }
    }
}

struct TreeRow: View {
    @ObservedObject var app: Workspace
    @EnvironmentObject private var choice:ListChoice<SidebarRow>
    var item: FileNode
    var depth: Int
    let section:SidebarRow.Section
    @State private var hover = false
    var body: some View {
        if let children = item.children {
            let folded = app.collapsed.contains(item.id)
            let row = SidebarRow(section:section,path:item.id,folder:true)
            let picked = choice.includes(row)
            VStack(alignment:.leading,spacing:0) {
                Button {
                    if choice.click(row,active:app.active?.url) {
                        app.toggleCollapsed(item.id)
                    }
                } label: {
                    HStack(spacing:7) {
                        Image(systemName:"chevron.right").disclosureRotation(!folded)
                            .font(.system(size:10,weight:.semibold)).foregroundStyle(Brand.muted).frame(width:10)
                        Image(systemName:picked && choice.value.members.count>1 ? "checkmark.circle.fill":"folder")
                            .font(.system(size:15,weight:.regular)).frame(width:17)
                        Text(item.title).font(.system(size:Brand.textSize,weight:.medium)).lineLimit(1)
                        Spacer(minLength:0)
                    }.padding(.leading,9+CGFloat(min(depth,5))*14).padding(.trailing,10)
                        .frame(height:Brand.rowHeight)
                        .foregroundStyle(picked ? Brand.accent:Color.primary)
                        .background(picked ? Brand.accent.opacity(0.115) : hover ? Color.primary.opacity(0.05) : .clear,in:RoundedRectangle(cornerRadius:Brand.radius))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .id(row).listRowID("sidebar.folder."+item.title).accessibilityAddTraits(picked ? .isSelected:[])
                    .overlay(alignment:.trailing) { if hover {
                        ToolButton("plus","在这里新建文稿",size:25) { app.newDocument(item.url) }.padding(.trailing,4)
                    } }
                    .onHover { hover = $0 }
                    .motion(Motion.hover,value:hover)
                    .help(item.url.displayPath)
                    .contextMenu {
                        let targets = choice.targets(row)
                        if targets.count > 1 {
                            FileSelectionMenu(app:app,targets:FileTargets(targets.map(\.url)))
                        } else {
                            Button("新建文稿",systemImage:"square.and.pencil"){ app.newDocument(item.url) }
                            Button("新建文件夹",systemImage:"folder.badge.plus"){ app.askNewFolder(in:item.url) }
                            Button("在 Finder 中显示",systemImage:"folder"){ app.reveal(item.url) }
                        }
                    }
                Fold(expanded:!folded) {
                    VStack(alignment:.leading,spacing:2) {
                        ForEach(children) { node in TreeRow(app:app,item:node,depth:depth+1,section:section) }
                        if children.isEmpty {
                            Button("新建文稿"){ app.newDocument(item.url) }.buttonStyle(.plain).foregroundStyle(Brand.muted)
                                .font(.caption).padding(.leading,46).padding(.vertical,6)
                        }
                    }.padding(.top,2)
                }
            }
        } else {
            FileLink(app:app,row:SidebarRow(section:section,path:item.id),indent:depth)
        }
    }
}

struct FileLink: View {
    @ObservedObject var app: Workspace
    @EnvironmentObject private var choice:ListChoice<SidebarRow>
    let row:SidebarRow
    private var url:URL {row.url}
    var indent: Int
    @State private var hover = false
    private var active: Bool { choice.includes(row,fallback:app.active?.url.path == row.path) }
    private var marked: Bool { app.favorites.contains(row.path) }
    @ViewBuilder private var actions:some View {
        let rows = choice.targets(row)
        if rows.count > 1 {
            FileSelectionMenu(app:app,targets:FileTargets(rows.map(\.url)),recent:rows.allSatisfy{$0.section == .recent})
        } else { FileMenu(app:app,url:url) }
    }
    var body: some View {
        Button {
            if choice.click(row,active:app.active?.url) {app.open(url)}
        } label: {
            HStack(spacing:8) {
                Image(systemName:active && choice.value.members.count>1 ? "checkmark.circle.fill":"doc.text")
                    .font(.system(size:14,weight:.regular)).frame(width:17)
                    .foregroundStyle(active ? Brand.accent : Brand.muted)
                Text(url.stem).font(.system(size:13.5,weight:active ? .medium : .regular)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength:1)
                if hover { Color.clear.frame(width:18,height:16) }
                else if marked { Image(systemName:"star.fill").font(.caption).foregroundStyle(Brand.accent) }
            }
            .foregroundStyle(active ? Brand.accent : Color.primary)
            .padding(.leading,indent > 0 ? 26+14*CGFloat(min(5,indent)) : 11)
            .padding(.trailing,10).frame(height:Brand.rowHeight)
            .background(active ? Brand.accent.opacity(0.115) : (hover ? Color.primary.opacity(0.05) : .clear),in:RoundedRectangle(cornerRadius:Brand.radius))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).id(row).help(url.displayPath)
            .listRowID("sidebar.file."+url.lastPathComponent)
            .accessibilityAddTraits(active ? .isSelected : [])
            .overlay(alignment:.trailing) {
                if hover {
                    Menu { actions } label: { Image(systemName:"ellipsis").frame(width:25,height:24).contentShape(Rectangle()) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                    .accessibilityLabel("文稿操作").padding(.trailing,4)
                }
            }
            .contextMenu { actions }
            .onHover { hover = $0 }
            .motion(Motion.hover,value:hover)
            .motion(Motion.tab,value:active)
            .motion(Motion.tab,value:marked)
    }
}

struct FileMenu: View {
    @ObservedObject var app:Workspace
    var url: URL
    var body: some View {
        let marked = app.favorites.contains(url.path)
        Button(marked ? "取消星标" : "添加星标",systemImage:marked ? "star.slash" : "star"){ app.toggleStar(url) }
        Button("重命名…",systemImage:"pencil"){ app.askRename(url) }
        Button("制作副本",systemImage:"plus.square.on.square"){ if let doc = app.open(url){ app.duplicate(doc) } }
        Button("版本历史",systemImage:"clock.arrow.circlepath"){ if app.open(url) != nil { app.modal = .history } }
        Divider()
        Button("在 Finder 中显示",systemImage:"folder"){ app.reveal(url) }
        Button("复制路径",systemImage:"doc.on.doc"){ app.copy(url.path) }
        if url.isInside(app.library.files) {
            Divider()
            Button("移到废纸篓",systemImage:"trash",role:.destructive){ app.trash(url) }
        } else if app.recent.contains(url.path) {
            Button("从最近打开中移除",systemImage:"minus.circle") { app.recent.removeAll { $0 == url.path }; app.scheduleState() }
        }
    }
}
