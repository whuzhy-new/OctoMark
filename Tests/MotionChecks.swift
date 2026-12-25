import AppKit
import WebKit

/// Sample the native editor, not just the model flags. A jump to the right final
/// state still fails if the component has no intermediate sizes.
@MainActor enum MotionChecks {
    static func run(_ app:Workspace) async throws {
        guard let path = ProcessInfo.processInfo.environment["OCTOMARK_TEST_HOME"],
              URL(fileURLWithPath:path).normalized.path == app.library.root.path,
              Bundle.main.bundleIdentifier == "studio.octomark.mac.qa" else {
            throw FileFailure("动效检查需要隔离工作区")
        }
        await Capture.wait(1)
        guard let doc = app.active,let window = NSApp.windows.first(where:{$0.isVisible && $0.canBecomeMain}) else {
            throw FileFailure("未能打开走查窗口")
        }
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || Motion.forceReduced
        window.setContentSize(.init(width:1200,height:740))
        app.sidebar = false
        app.outline = false
        app.setMode(.edit)
        await Capture.wait(0.7)
        guard let editor = doc.editor,let view = editor.scrollView else {throw FileFailure("未能打开编辑区")}
        var failed = [String]()
        func check(_ condition:Bool,_ name:String) {
            if !condition { failed.append(name) }
            print(condition ? "PASS" : "FAIL",name)
        }
        func sample(_ name:String,width:Bool = false,reader:WKWebView? = nil,_ change:()->Void) async {
            func size() -> Int { Int((reader?.frame.width ?? (width ? view.frame.width:view.frame.height)).rounded()) }
            let initial = size()
            var frames = [initial]
            change()
            for _ in 0..<30 {
                await Capture.wait(0.012)
                let next = size()
                if next != frames.last { frames.append(next) }
            }
            let final = size()
            let middle = frames.contains { $0 > min(initial,final) && $0 < max(initial,final) }
            print("FRAMES",name,frames)
            check(final != initial && (reduced ? !middle : middle),name)
        }
        let original = view.frame.size
        await sample("收起格式栏") { app.showFormatting = false }
        await sample("展开格式栏") { app.showFormatting = true }
        await sample("展开查找栏") { app.beginFind() }
        await sample("展开替换行") { app.beginFind(replace:true) }
        await sample("收起替换行") { app.beginFind() }
        await sample("关闭查找栏") { app.endFind() }
        await sample("隐藏状态栏") { app.prefs.showStatus = false }
        await sample("恢复状态栏") { app.prefs.showStatus = true }
        await sample("展开固定大纲",width:true) { app.showsOutline = true }
        await sample("收起固定大纲",width:true) { app.showsOutline = false }
        await sample("进入专注模式") { app.focus = true }
        await sample("退出专注模式") { app.dismissFocus() }
        await sample("显示保存警告") { doc.writeIssue = "走查样例" }
        await sample("关闭保存警告") { doc.writeIssue = nil }
        if !reduced {
            await sample("展开原生侧栏",width:true) { app.sidebar = true }
            await sample("收起原生侧栏",width:true) { app.sidebar = false }
        }
        app.beginFind(replace:true)
        await Capture.wait(0.05)
        app.endFind()
        await Capture.wait(0.04)
        app.beginFind()
        await Capture.wait(0.32)
        check(doc.findShown && !doc.replaceShown && view.frame.height < original.height,"快速切换后保留最后一次查找操作")
        app.endFind()
        await Capture.wait(0.32)
        check(editor === doc.editor && view.frame.size == original && window.firstResponder === editor.view,"折叠完成后编辑区尺寸和焦点恢复")
        await sample("编辑切换到分屏",width:true) { app.setMode(.split) }
        check(doc.editor === editor && doc.reader != nil,"分屏保留原编辑器")
        guard let web = doc.reader?.web else {throw FileFailure("未能打开阅读区")}
        try await doc.reader?.waitForLayout()
        doc.jump(line:12,select:true)
        await Capture.wait(0.3)
        func checkAnchor(_ name:String) async throws {
            // Position reporting rounds down to a line. Measure the target heading
            // itself so a subpixel scroll offset does not look like a missing line.
            let script = "document.querySelector('h2[data-line=\"12\"]').getBoundingClientRect().top"
            let top = try await web.evaluateJavaScript(script,in:nil,contentWorld:.page) as? Double
            print("ANCHOR",name,top ?? -1,doc.visibleLine)
            check(abs((top ?? -1)-20) <= 1 && doc.visibleLine == 12,name)
        }
        try await checkAnchor("定位目标段落")
        await sample("分屏切换到阅读",reader:web) { app.setMode(.read) }
        try await checkAnchor("展开阅读区保留段落")
        await sample("阅读切换到分屏",reader:web) { app.setMode(.split) }
        try await checkAnchor("收窄阅读区保留段落")
        check(doc.reader?.web === web,"切换分屏保留原阅读器")
        app.setMode(.read)
        await Capture.wait(0.06)
        app.setMode(.edit)
        await Capture.wait(0.45)
        check(doc.editor?.view.window === window && doc.reader == nil,"快速切换模式后只保留可见的编辑器")
        app.beginFind()
        await Capture.wait(0.36)
        app.prefs.openMode = .edit
        app.newDocument(name:"动效测试")
        guard let next = app.active,next !== doc else { throw FileFailure("新建测试标签失败") }
        await Capture.wait(0.45)
        check(next.editor?.view.window === window && window.firstResponder === next.editor?.view,"切换标签后旧查找栏不夺取焦点")
        var restored = true
        for delay in [0.06,0.03,0.10,0.06,0.02,0.04,0.08,0.06] {
            app.cycleTab(-1)
            await Capture.wait(delay)
            app.cycleTab(1)
            await Capture.wait(0.45)
            let correct = app.active === next && next.editor?.view.window === window &&
                window.firstResponder === next.editor?.view && doc.editor == nil
            if !correct {
                print("TAB",delay,"active",app.active === next,"mounted",next.editor?.view.window === window,
                      "previous",doc.editor != nil,"responder",String(describing:window.firstResponder.map {type(of:$0)}))
            }
            restored = restored && correct
        }
        check(restored,"快速切换标签后编辑焦点与文稿一致")
        app.close(doc)
        await Capture.wait(0.36)
        check(app.docs.count == 1 && next.editor?.scrollView?.frame.size == original,"最后一对标签收起后正文尺寸复原")
        window.setContentSize(.init(width:760,height:580))
        await Capture.wait(0.4)
        app.showsOutline = true
        await Capture.wait(0.32)
        check(app.compactOutline && app.floatingOutline,"窄窗口展开浮动大纲")
        app.dismissFocus()
        await Capture.wait(0.32)
        check(!app.floatingOutline && !app.outline,"关闭浮动大纲保留固定大纲偏好")
        if !failed.isEmpty {throw FileFailure(failed.joined(separator:"、"))}
        print("MOTION PASS",reduced ? "reduced":"standard")
    }
}
