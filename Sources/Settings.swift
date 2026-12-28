import SwiftUI

private enum SettingsTab:Int,CaseIterable,Identifiable {
    case general,editing,appearance,about
    var id:Int {rawValue}
    var title:String {
        switch self {
        case .general: "通用"
        case .editing: "编辑"
        case .appearance: "外观"
        case .about: "关于"
        }
    }
    var icon:String {
        switch self {
        case .general: "gearshape"
        case .editing: "pencil.line"
        case .appearance: "circle.lefthalf.filled"
        case .about: "info.circle"
        }
    }
}

private struct SettingsTabs:View {
    @Binding var current:SettingsTab
    @Namespace private var selection
    @State private var hover:SettingsTab?
    @FocusState private var focused:SettingsTab?

    var body:some View {
        HStack(spacing:0) {
            ForEach(SettingsTab.allCases) { tab in
                let active = current == tab
                Button {
                    current = tab
                } label:{
                    HStack(spacing:7) {
                        Image(systemName:tab.icon)
                            .font(.system(size:15,weight:.medium)).frame(width:18)
                        Text(tab.title).font(.system(size:14,weight:active ? .semibold:.regular))
                    }
                    .foregroundStyle(active ? Brand.accent : hover==tab ? Color.primary:Brand.muted)
                    .frame(maxWidth:.infinity).frame(height:34)
                    .background(focused == tab ? Brand.muted.opacity(0.11) : hover == tab ? Brand.muted.opacity(0.065):.clear,in:.rect(cornerRadius:Brand.radius))
                    .padding(.horizontal,4).padding(.bottom,7)
                    .overlay(alignment:.bottom) {
                        if active {
                            Capsule().fill(Brand.accent).frame(width:58,height:2.5)
                                .matchedGeometryEffect(id:"selection",in:selection)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(active ? .isSelected:[])
                .focused($focused,equals:tab)
                .onMoveCommand { direction in
                    guard direction == .left || direction == .right else {return}
                    let n = SettingsTab.allCases.count
                    let step = direction == .left ? -1:1
                    if let target = SettingsTab(rawValue:(tab.rawValue+step+n)%n) {
                        current=target
                        focused=target
                    }
                }
                .onHover { over in
                    if over {hover=tab} else if hover==tab {hover=nil}
                }
            }
        }
        .background(alignment:.bottom) {Brand.line.frame(height:1)}
        .motion(Motion.tab,value:current)
        .motion(Motion.hover,value:hover)
        .accessibilityElement(children:.contain)
        .accessibilityLabel("设置分类")
    }
}

struct SettingsPanel:View {
    @ObservedObject var app:Workspace
    @State private var page = SettingsTab.general
    @State private var showingGallery = false
    @Environment(\.colorScheme) private var scheme
    var body:some View {
        VStack(spacing:0) {
            SheetTitle("设置",escapeCloses:page != .appearance || !showingGallery).padding(.bottom,12)
            SettingsTabs(current:$page)
            PageSwap(key:page) {
                if page == .about {about}
                else if page == .appearance {
                    AppearanceEditor(app:app) { showingGallery = $0 }
                        .padding(.horizontal,6).padding(.top,Brand.gutter)
                } else {
                    ScrollView {
                        VStack(alignment:.leading,spacing:20) {
                            switch page {
                            case .general: general
                            case .editing: editing
                            case .appearance, .about: EmptyView()
                            }
                        }.padding(.horizontal,6).padding(.top,20).padding(.bottom,6)
                    }
                }
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity)
        }.padding(Brand.sheetPadding).frame(width:512,height:522)
            #if OCTOMARK_QA
            .onReceive(NotificationCenter.default.publisher(for:Notification.Name("OctoMark.QA.settingsPage"))) { notification in
                if let number = notification.object as? Int,let tab = SettingsTab(rawValue:number) {page = tab}
            }
            #endif
    }

    private func section<Rows:View>(_ title:String,@ViewBuilder rows:()->Rows) -> some View {
        VStack(alignment:.leading,spacing:7) {
            Text(title).font(.system(size:Brand.helpSize,weight:.medium)).foregroundStyle(Brand.muted)
            VStack(alignment:.leading,spacing:0) { rows() }
                .padding(.horizontal,14).padding(.vertical,3)
                .background(app.prefs.color("panel",scheme).opacity(0.65),in:.rect(cornerRadius:13))
        }
    }
    private func option(_ name:String,_ value:Binding<Bool>) -> some View {
        HStack {
            Text(name)
            Spacer()
            Toggle(name,isOn:value).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }.frame(height:37)
    }
    @ViewBuilder private var general:some View {
        section("打开文稿") {
            DefaultAppControl()
            Divider()
            HStack {
                Text("默认模式")
                Spacer()
                Picker("新建或打开文稿时",selection:$app.prefs.openMode) {
                    ForEach(DisplayMode.allCases){Text($0.title).tag($0)}
                }.labelsHidden().fixedSize()
            }.frame(height:39)
            Divider()
            option("启动时恢复上次打开的标签页",$app.prefs.restore)
            Divider()
            option("显示底部状态栏",$app.prefs.showStatus)
        }
        VStack(alignment:.leading,spacing:9) {
            section("文稿库") {
                option("自动保存「我的文稿」",$app.prefs.autoSave)
                Divider()
                Button {app.reveal(app.library.files)} label:{
                    Label("在 Finder 中查看文稿库",systemImage:"folder").foregroundStyle(Brand.accent)
                        .frame(maxWidth:.infinity,alignment:.leading).frame(height:39).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Text("外部文件的修改保留在本机草稿中，按 ⌘S 写回原文件。")
                .font(.callout).foregroundStyle(Brand.muted)
        }
    }
    @ViewBuilder private var editing:some View {
        section("编辑区") {
            option("Markdown 语法高亮",$app.prefs.highlightSource)
            Divider()
            option("源码使用等宽字体",$app.prefs.useMonoSource)
            Divider()
            option("自动续写列表和引用",$app.prefs.smartLists)
            Divider()
            option("聚焦当前段落",$app.prefs.paragraphFocus)
        }
        VStack(alignment:.leading,spacing:9) {
            section("预览") {
                option("分屏同步滚动",$app.prefs.syncScroll)
                Divider()
                option("将单个换行显示为换行",$app.prefs.softBreaks)
                Divider()
                option("加载 HTTPS 网络图片",$app.prefs.allowRemoteImages)
            }
            Text("开启网络图片后，文稿会向图片所在的网站发送请求。").font(.callout).foregroundStyle(Brand.muted)
        }
    }
    private var about:some View {
        VStack(spacing:14) {
            BrandLockup(width:230)
            Text("版本 \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") · macOS 26")
                .foregroundStyle(Brand.muted)
            Text("文稿、历史和偏好设置保存在这台 Mac 上。").font(.callout)
            UpdateSettings()
            Button("第三方许可声明") {
                if let u = Bundle.main.url(forResource:"Licenses",withExtension:"txt") { NSWorkspace.shared.open(u) }
            }.buttonStyle(.plain).foregroundStyle(Brand.accent)
        }
    }
}

struct StatisticsPanel:View {
    @ObservedObject var doc:Manuscript
    var body:some View {
        VStack(spacing:16) {
            SheetTitle("文稿统计")
            let idx = doc.index
            let stats = [
                ("字数",idx.words.formatted()),("字符（含空格）",idx.chars.formatted()),("预计阅读","约 \(idx.minutes) 分钟"),
                ("标题",idx.headings.count.formatted()),("行数",idx.lineStarts.count.formatted()),
                ("已完成任务","\(idx.taskDone) / \(idx.taskTotal)"),("文件编码",doc.format.name),
                ("换行符",doc.format.newline == "\r\n" ? "CRLF" : doc.format.newline == "\r" ? "CR" : "LF")
            ]
            ForEach(stats,id:\.0) { pair in
                HStack { Text(pair.0).foregroundStyle(Brand.muted);Spacer();Text(pair.1).monospacedDigit() }
            }
            Text("字数按中日韩文字和英文单词估算，跳过围栏代码。").foregroundStyle(Brand.muted).font(.caption)
        }.padding(Brand.sheetPadding).frame(width:356)
    }
}
struct ShortcutGuide:View {
    let shortcuts = [
        ("新建文稿","⌘N"),("新建、恢复已关闭标签页","⌘T  /  ⇧⌘T"),("切换标签页","⇧⌘[  /  ⇧⌘]"),("打开文稿或文件夹","⌘O"),("搜索文稿库","⌘K"),("命令面板","⇧⌘P"),("保存","⌘S"),("另存为","⇧⌘S"),
        ("编辑、分屏、阅读","⌘1  /  ⌘2  /  ⌘3"),("切换专注模式","⇧⌘F"),("切换大纲","⌥⌘O"),("添加或取消星标","⌘D"),
        ("逐项选中或取消","⌘ 点按"),("选中两项之间的所有项目","⇧ 点按"),("追加一段选择","⇧⌘ 点按"),
        ("调整选区","⇧ 方向键"),("全选当前列表","⌘A"),("取消多选","Esc"),
        ("查找、替换","⌘F  /  ⌥⌘F"),("下一处、上一处","⌘G  /  ⇧⌘G"),("粗体、斜体、行内代码","⌘B  /  ⌘I  /  ⌘E"),
        ("插入表格","⌥⌘T"),("表格操作菜单","⌥↩"),("移到下一格、上一格","Tab  /  ⇧Tab"),
        ("框选单元格","⇧ 点按"),("格内换行、退出表格","↩  /  ⌘↩"),
        ("任务列表","⇧⌘L"),("插入链接","⇧⌘K"),("撤销、重做","⌘Z  /  ⇧⌘Z"),("关闭当前或选中的标签页","⌘W"),("打印","⌘P"),("设置","⌘,")
    ]
    var body:some View {
        VStack {
            SheetTitle("键盘快捷键")
            ScrollView {
                VStack(spacing:0) {
                    ForEach(shortcuts,id:\.0) { pair in
                        HStack {
                            Text(pair.0)
                            Spacer()
                            Text(pair.1).font(.system(size:13,weight:.medium)).foregroundStyle(Brand.muted)
                        }.padding(.vertical,8)
                        Divider()
                    }
                }.padding(.trailing,6)
            }
        }.frame(width:414,height:410).padding(Brand.sheetPadding)
    }
}
