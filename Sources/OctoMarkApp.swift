import SwiftUI

@main
struct OctoMarkApp:App {
    @NSApplicationDelegateAdaptor(Lifecycle.self) var lifecycle
    @StateObject var app = Workspace.shared
    var body: some Scene {
        Window("OctoMark",id:"main") {
            MainWindow(app:app)
                .onOpenURL { url in app.openFromSystem([url]) }
                .onExitCommand { app.dismissFocus() }
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width:1330,height:842)
        .windowResizability(.contentMinSize)
        .commands { NativeCommands(app:app) }
    }
}

@MainActor
final class Lifecycle:NSObject,NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification:Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        let app = Workspace.shared
        app.launch()
        #if OCTOMARK_QA
        for window in NSApp.windows where window.canBecomeMain { window.title = "OctoMark · 走查" }
        QAController.runIfRequested(app)
        #else
        AppUpdates.shared.start {
            guard app.flushAll() else {
                app.fail("有草稿未能保存。请先处理文稿中的保存提示，再安装更新。")
                return false
            }
            return true
        }
        #endif
    }
    func application(_ application:NSApplication,open urls:[URL]) {
        Workspace.shared.openFromSystem(urls)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        let app = Workspace.shared
        if app.flushAll() { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "有草稿未能写入。"
        alert.informativeText = "返回编辑器另存文稿，避免丢失改动。"
        alert.addButton(withTitle:"返回编辑器")
        alert.runModal()
        return .terminateCancel
    }
}

struct NativeCommands: Commands {
    @ObservedObject var app:Workspace
    var disabled:Bool { app.modal != nil || app.active == nil }
    var body:some Commands {
        CommandGroup(replacing:.newItem) {
            Button("新建文稿"){ app.newDocument() }.keyboardShortcut("n").disabled(app.modal != nil)
            Button("新建标签页"){ app.newDocument() }.keyboardShortcut("t").disabled(app.modal != nil)
            Button("恢复关闭的标签页"){app.reopenTab()}.keyboardShortcut("t",modifiers:[.command,.shift]).disabled(app.modal != nil || app.closedTabs.isEmpty)
            Button("打开…"){app.chooseFiles()}.keyboardShortcut("o").disabled(app.modal != nil)
            Button("打开文件夹…"){app.chooseFiles(folder:true)}.keyboardShortcut("o",modifiers:[.shift,.command]).disabled(app.modal != nil)
            Menu("最近打开"){
                ForEach(app.recent.prefix(15),id:\.self) { path in
                    let url = URL(fileURLWithPath:path)
                    Button(url.lastPathComponent){app.open(url)}
                }
                Divider()
                Button("清除最近记录") { app.recent = [];app.scheduleState() }
            }.disabled(app.recent.isEmpty || app.modal != nil)
        }
        CommandGroup(replacing:.saveItem){
            Button("关闭文稿"){
                if !ListKeys.route(.close),let doc = app.active {app.close(doc)}
            }.keyboardShortcut("w").disabled(disabled)
            Button("保存"){ if let doc = app.active {app.save(doc)} }.keyboardShortcut("s").disabled(disabled)
            Button("另存为…"){ if let doc = app.active {app.saveCopy(doc)} }.keyboardShortcut("s",modifiers:[.command,.shift]).disabled(disabled)
            Button("版本历史…"){ app.modal = .history }.disabled(disabled)
            if let doc = app.active { Menu("导出与复制"){ ExportMenu(app:app,doc:doc) }.disabled(disabled) }
        }
        CommandGroup(replacing:.appSettings) {
            CheckForUpdatesButton().disabled(app.modal != nil)
            Divider()
            Button("设置…"){app.modal = .preferences}.keyboardShortcut(",").disabled(app.modal != nil)
        }
        CommandGroup(replacing:.printItem){
            Button("打印…"){if let doc = app.active {app.export(doc,as:.print)}}.keyboardShortcut("p").disabled(disabled)
        }
        CommandGroup(replacing:.undoRedo) {
            Button("撤销"){app.performHistory(redo:false)}.keyboardShortcut("z")
            Button("重做"){app.performHistory(redo:true)}.keyboardShortcut("z",modifiers:[.command,.shift])
        }
        CommandGroup(after:.pasteboard) {
            Divider()
            Button("搜索文稿…"){app.modal = .search}.keyboardShortcut("k").disabled(app.modal != nil)
            Button("命令面板…"){app.modal = .commands}.keyboardShortcut("p",modifiers:[.command,.shift]).disabled(app.modal != nil)
            Button("查找…"){app.beginFind()}.keyboardShortcut("f").disabled(disabled)
            Button("查找与替换…"){app.beginFind(replace:true)}.keyboardShortcut("f",modifiers:[.command,.option]).disabled(disabled)
            Button("查找下一处"){app.find(1)}.keyboardShortcut("g").disabled(disabled)
            Button("查找上一处"){app.find(-1)}.keyboardShortcut("g",modifiers:[.command,.shift]).disabled(disabled)
        }
        CommandMenu("格式") {
            Group {
                Button("粗体"){app.format(.bold)}.keyboardShortcut("b")
                Button("斜体"){app.format(.italic)}.keyboardShortcut("i")
                Button("行内代码"){app.format(.code)}.keyboardShortcut("e")
                Button("高亮"){app.format(.highlight)}
                Button("删除线"){app.format(.strike)}
                Menu("标题") {
                    Button("正文"){app.format(.heading(0))}
                    ForEach(1...6,id:\.self){n in Button("标题 \(n)"){app.format(.heading(n))}}
                }
                Divider()
                Button("无序列表"){app.format(.list)}
                Button("有序列表"){app.format(.ordered)}
                Button("任务列表"){app.format(.task)}.keyboardShortcut("l",modifiers:[.command,.shift])
                Button("引用"){app.format(.quote)}
                Button("分隔线"){app.format(.rule)}
                Divider()
                Button("插入链接…"){app.askLink()}.keyboardShortcut("k",modifiers:[.command,.shift])
                Button("插入图片…"){if let doc=app.active{app.pickImage(doc)}}
                Button("插入表格…"){app.modal = .table}.keyboardShortcut("t",modifiers:[.command,.option])
                TableCommands(app:app)
                Button("代码块"){app.format(.codeBlock)}
                Button("数学公式"){app.format(.math)}
            }.disabled(disabled)
        }
        CommandGroup(after:.toolbar) {
            Divider()
            Button("编辑"){app.setMode(.edit)}.keyboardShortcut("1").disabled(disabled)
            Button("分屏"){app.setMode(.split)}.keyboardShortcut("2").disabled(disabled)
            Button("阅读"){app.setMode(.read)}.keyboardShortcut("3").disabled(disabled)
            Button(app.focus ? "退出专注模式" : "专注模式"){app.focus.toggle()}.keyboardShortcut("f",modifiers:[.command,.shift])
            Toggle("显示大纲",isOn:$app.showsOutline).keyboardShortcut("o",modifiers:[.option,.command])
            Toggle("显示格式栏",isOn:$app.showFormatting)
            Toggle("同步滚动",isOn:$app.prefs.syncScroll)
            Divider()
            Button("字号增大"){app.prefs.fontSize = min(30,app.prefs.fontSize+1)}.keyboardShortcut("=")
            Button("字号减小"){app.prefs.fontSize = max(12,app.prefs.fontSize-1)}.keyboardShortcut("-")
            Button("实际大小"){app.prefs.fontSize = 17}.keyboardShortcut("0")
        }
        CommandMenu("文稿"){
            Button("添加或取消星标"){
                if !ListKeys.route(.star),let doc = app.active {app.toggleStar(doc.url)}
            }.keyboardShortcut("d").disabled(app.modal != nil || (app.active == nil && app.roots.isEmpty))
            Button("统计信息"){app.modal = .statistics}.disabled(disabled)
            Button("后退"){app.navigate(back:true)}.keyboardShortcut("[").disabled(app.goBack.isEmpty || app.modal != nil)
            Button("前进"){app.navigate(back:false)}.keyboardShortcut("]").disabled(app.goForward.isEmpty || app.modal != nil)
            Button("下一标签页"){app.cycleTab(1)}.keyboardShortcut("]",modifiers:[.shift,.command]).disabled(app.docs.count<2 || app.modal != nil)
            Button("上一标签页"){app.cycleTab(-1)}.keyboardShortcut("[",modifiers:[.shift,.command]).disabled(app.docs.count<2 || app.modal != nil)
            Button("刷新文稿库"){app.rescan()}.keyboardShortcut("r")
        }
        CommandGroup(replacing:.help) {
            Button("键盘快捷键"){app.modal = .shortcuts}.keyboardShortcut("/")
            Button("欢迎使用 OctoMark"){app.open(app.library.welcome,mode:.read)}.disabled(app.modal != nil)
        }
    }
}
