#if OCTOMARK_QA
import AppKit
import WebKit
import PDFKit

@MainActor
final class Integration {
    let app:Workspace
    var successes = 0
    var failures = [String]()
    var folder:URL { app.library.root.appendingPathComponent("Artifacts",isDirectory:true) }
    init(_ app:Workspace) { self.app = app }
    func check(_ condition:@autoclosure () throws->Bool, _ label:String) rethrows {
        if try condition() { successes += 1; print("PASS",label) }
        else { failures.append(label);print("FAIL",label) }
    }
    func evaluate(_ d:Manuscript,_ script:String) async throws -> Any {
        guard let bridge = d.reader, let web = bridge.web else { throw FileFailure("没有预览视图") }
        try await bridge.waitForLayout()
        let result = try await web.evaluateJavaScript(script,in:nil,contentWorld:.page)
        return result ?? NSNull()
    }
    func settle(_ n:Double = 0.32) async { await Capture.wait(n) }
    func run() async throws {
        guard let root = ProcessInfo.processInfo.environment["OCTOMARK_TEST_HOME"],
              !root.isEmpty, URL(fileURLWithPath:root).normalized.path == app.library.root.path,
              Bundle.main.bundleIdentifier == "studio.octomark.mac.qa" else { throw FileFailure("需要独立走查目录") }
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        await settle(1.4)
        guard let d = app.active, d.url == app.library.welcome else {throw FileFailure("需要全新工作区")}
        check(!MarkdownAssociation.available,"隔离版无法更改默认应用")
        check(MarkdownAssociation.type?.identifier == "net.daringfireball.markdown","Markdown 文件类型")
        do {
            try await MarkdownAssociation.install()
            check(false,"隔离版没有权限更改系统设置")
        } catch {check(!MarkdownAssociation.available,"实际调用也无法在隔离版修改系统设置")}
        do {
            try await MarkdownAssociation.request({throw CocoaError(.userCancelled)},verify:{true})
            check(false,"模拟系统取消")
        } catch {check(MarkdownAssociation.message(for:error).contains("已取消"),"模拟取消，显示系统关联未变")}
        do {
            try await MarkdownAssociation.request({},verify:{false})
            check(false,"回读不一致不报成功")
        } catch {check(MarkdownAssociation.message(for:error).contains("还没有切换"),"模拟回读不一致提示重试")}
        var attempts = 0
        try await MarkdownAssociation.request({attempts += 1},verify:{attempts == 1})
        check(attempts == 1,"模拟失败后可重新提交且只调用一次")
        let title = try await evaluate(d,"document.querySelector('h1').innerText") as? String
        check(title?.contains("OctoMark") == true,"首次载入标题")
        let pixels = try await evaluate(d,"document.images[0].naturalWidth") as? Int
        check((pixels ?? 0)>900,"文稿目录相对图片")
        if ProcessInfo.processInfo.arguments.contains("--tables") {
            try await tableChecks()
            if !failures.isEmpty {throw FileFailure(failures.joined(separator:" | "))}
            print("TABLES PASS",successes)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--lists") {
            do { try await listChecks() }
            catch {
                app.modal=nil
                await settle(0.5)
                throw error
            }
            if !failures.isEmpty {throw FileFailure(failures.joined(separator:" | "))}
            print("LISTS PASS",successes)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--writing") {
            try await visualWriting()
            if !failures.isEmpty {throw FileFailure(failures.joined(separator:" | "))}
            print("WRITING PASS")
            return
        }
        try await renderingStyles(d)
        if !ProcessInfo.processInfo.arguments.contains("--no-pdf") { try await export(d) }
        try await copyRichText(d)
        try await preview(d)
        try await editor()
        try await files(d)
        try await longDocument()
        try await edgeCases()
        try await visualWriting()
        try await readingEdits()
        try await sharedFormatting()
        try await readingBreaks()
        try await listBackspace()
        try await tabIndent()
        try await preservedParagraphs()
        try await groupedTabs()
        try await readingSelection()
        try await layoutRecovery()
        print("TOTAL",successes,"passed",failures.count,"failed")
        if !failures.isEmpty {throw FileFailure(failures.joined(separator:" | "))}
        app.pasteboard.releaseGlobally()
        print("INTEGRATION PASS")
    }
    func renderingStyles(_ d:Manuscript) async throws {
        let source = d.text, revision = d.reader?.testRenderVersion
        let saved = app.prefs
        defer { app.prefs = saved }
        app.prefs.renderStyleID = "unknown"
        check(app.prefs.renderStyle.id == "octomark","未识别的风格回退为 OctoMark")
        for style in ReadingStyle.all {
            app.prefs.renderStyleID = style.id
            await settle(0.09)
            let id = try await evaluate(d,"document.querySelector('#paper').dataset.style") as? String
            check(id == style.id && d.text == source && d.reader?.testRenderVersion == revision,"切换风格不重建正文或修改原文 · "+style.title)
        }
        app.prefs.renderStyleID = "openai"
        app.prefs.paper = .dark
        let publication = Publication(d,app:app)
        defer { publication.stop() }
        try await publication.prepare()
        let html = try await publication.html()
        check(html.contains("data-style=\"openai\"") && !html.contains("data-appearance=\"dark\""),"夜读时导出白纸 HTML 并保留 OpenAI 排版")
        if !ProcessInfo.processInfo.arguments.contains("--no-pdf") {
            let file = folder.appendingPathComponent("OpenAI.pdf")
            let printed = try await publication.printDocument(pdf:file)
            check(printed && PDFDocument(url:file)?.string?.contains("OctoMark") == true,"OpenAI 风格导出可检索 PDF")
        }
    }

    func export(_ d:Manuscript) async throws {
        print("START EXPORT")
        let p = Publication(d,app:app)
        defer { p.stop() }
        try await p.prepare()
        let html = try await p.html()
        try html.write(to:folder.appendingPathComponent("欢迎.html"),atomically:true,encoding:.utf8)
        check(html.contains("data:image/png;base64,") && html.contains("欢迎使用 OctoMark") && !html.contains("<script") && !html.contains("data-task"),"独立 HTML 包含本地图片且无脚本")
        let pdf = folder.appendingPathComponent("欢迎.pdf")
        let result = try await p.printDocument(pdf:pdf)
        guard let file = PDFDocument(url:pdf) else { throw FileFailure("PDF 读取失败") }
        print("PDF",file.pageCount,file.string?.count ?? 0,file.page(at:0)?.bounds(for:.mediaBox) ?? .zero)
        check(!file.findString("长公式",withOptions:[]).isEmpty && !file.findString("更多写法见",withOptions:[]).isEmpty,"PDF 中文部首补充字符可搜索")
        check(result && (2...4).contains(file.pageCount),"A4 PDF 分页")
        let text = (file.string ?? "").filter{!$0.isWhitespace}
        check(text.contains("OctoMark") && text.contains("带走你的文字") && text.contains("快捷键") && !file.findString("带走你的文字",withOptions:[]).isEmpty,"PDF 可检索并保留首尾内容")
    }
    func copyRichText(_ d:Manuscript) async throws {
        guard app.pasteboard.name != .general else { throw FileFailure("隔离剪贴板不可用") }
        app.export(d,as:.rich)
        for _ in 0..<180 {
            if !app.exporting {break}
            await settle(0.08)
        }
        check(!app.exporting && app.pasteboard.string(forType:.html)?.contains("欢迎使用 OctoMark")==true,"隔离剪贴板可取得 HTML")
        check(app.pasteboard.string(forType:.string)?.contains("带走你的文字")==true && app.pasteboard.data(forType:.rtf)?.isEmpty==false,"富文本和纯文本均可读回")
        app.copy("let reader = \"OctoMark\"")
        check(app.pasteboard.string(forType:.string)=="let reader = \"OctoMark\"","复制代码覆盖隔离剪贴板")
    }
    func preview(_ d:Manuscript) async throws {
        let initial = d.text
        _ = try await evaluate(d,"document.querySelectorAll('li.task input')[1].click(); true")
        await settle(0.56)
        check(d.text.contains("- [x] 勾选这一项") && d.index.taskDone == 2,"点击阅读区任务同步源文")
        check(d.undo.canUndo,"任务登记撤销")
        d.undo.undo()
        await settle(0.50)
        check(d.text == initial && d.index.taskDone == 1,"阅读区任务可撤销")
        d.jump(line:17,select:true)
        await settle()
        let pos = try await evaluate(d,"scrollY") as? Double
        check((pos ?? 0)>0 && d.progress>0.1,"跳到标题时阅读进度更新")
        app.setMode(.split)
        await settle(0.68)
        guard let editor = d.editor, let scroll = editor.scrollView else {throw FileFailure("分屏没有编辑器")}
        check(abs(scroll.frame.width-(d.reader?.web?.frame.width ?? 0))<=1,"初始分屏等宽")
        print("SPLIT",scroll.documentVisibleRect.minY,d.visibleLine,d.position.line)
        check(scroll.documentVisibleRect.minY>0 && d.visibleLine == 17,"切换分屏保持阅读段落")
        d.jump(line:0,select:true)
        await settle()
        check(scroll.documentVisibleRect.minY == 0 && editor.view.frame.minY == 0,"编辑区第一行未裁切")
        scroll.contentView.scroll(to:NSPoint(x:0,y:320))
        scroll.reflectScrolledClipView(scroll.contentView)
        await settle(0.44)
        let sync = try await evaluate(d,"scrollY") as? Double
        check((sync ?? 0)>0 && d.visibleLine>1,"编辑滚动同步到预览")
        _ = try await evaluate(d,"window.dispatchEvent(new Event('wheel'));scrollTo(0,0);true")
        await settle(0.48)
        check(scroll.documentVisibleRect.minY <= 1 && d.visibleLine==0,"预览滚动同步到编辑区")
        app.prefs.syncScroll = false
        await settle()
        scroll.contentView.scroll(to:NSPoint(x:0,y:216))
        await settle()
        let unsync = try await evaluate(d,"scrollY") as? Double
        check((unsync ?? 100) <= 1,"关闭同步后两侧独立滚动")
        app.prefs.syncScroll = true
        d.jump(line:0,select:true)
        app.setMode(.read)
        await settle(0.52)
        _ = try await evaluate(d,"document.querySelector('[data-wiki]').click();true")
        await settle(0.64)
        check(app.active?.displayName == "Markdown 速查","双链定位到另一份文稿")
        app.navigate(back:true)
        await settle(0.65)
        check(app.active === d && !app.goForward.isEmpty,"跨文件返回")
        app.navigate(back:false)
        await settle()
        check(app.active?.displayName == "Markdown 速查","跨文件前进")
        app.activate(d)
        await settle(0.55)
        let result = try await evaluate(d,"document.querySelector('h1')?.innerText") as? String
        check(result?.contains("OctoMark") == true,"重复激活标签可正常显示")
    }
    func editor() async throws {
        app.newDocument(name:"编辑验证")
        app.setMode(.edit)
        await settle(0.55)
        guard let d = app.active, let b = d.editor else { throw FileFailure("新建编辑器失败") }
        let initial = "第一行\n\n折页🐙\n\n- [ ] 任务"
        b.view.insertText(initial,replacementRange:.init(location:0,length:0))
        await settle(0.22)
        check(d.dirty && d.text == initial,"原生输入法提交文字")
        let sel = (initial as NSString).range(of:"折页🐙")
        b.select(sel)
        app.format(.bold)
        await settle(0.18)
        check(d.text.contains("**折页🐙**") && d.selectionCount == 3,"加粗与中文、表情选区")
        check(d.undo.canUndo && b.view.undoManager == nil,"格式修改登记撤销")
        app.performHistory(redo:false)
        await settle(0.22)
        check(d.text == initial && d.undo.canRedo,"编辑器撤销")
        app.performHistory(redo:true)
        await settle(0.22)
        check(d.text.contains("**折页🐙**"),"编辑器重做")
        app.beginFind(replace:true)
        d.query = "折页"
        d.replacement = "读书"
        await settle()
        check(d.resultText == "1 / 1","编辑器查找中文")
        b.replace(all:true)
        await settle(0.2)
        check(d.text.contains("读书🐙") && !d.text.contains("折页"),"全部替换保留相邻表情")
        app.endFind()
        b.select(.init(location:d.text.utf16.count,length:0))
        b.view.doCommand(by:#selector(NSResponder.insertNewline(_:)))
        await settle(0.25)
        check(d.text.hasSuffix("\n- [ ] "),"任务列表续行")
        b.view.doCommand(by:#selector(NSResponder.insertNewline(_:)))
        await settle(0.25)
        check(d.text.hasSuffix("任务\n"),"第二次回车退出空列表")
        await settle(0.6)
        try check(!d.dirty && (try String(contentsOf:d.url,encoding:.utf8)) == d.text,"文稿库自动保存")
        let before = d.text
        b.apply(.literal("最后一行",range:.init(location:before.utf16.count,length:0)))
        await settle(0.3)
        app.setMode(.read)
        await settle(0.6)
        app.setMode(.edit)
        await settle(0.5)
        d.undo.undo()
        await settle()
        check(d.text == before && d.editor?.view.string == before,"切到阅读再回编辑仍能撤销")
        app.renameTarget = d.url
        let old = d.url
        app.toggleStar(d.url)
        try app.rename("编辑验证·定稿")
        check(d.displayName == "编辑验证·定稿" && app.favorites.contains(d.url.path) && !app.fm.fileExists(atPath:old.path),"重命名后同步星标")
        check(!app.library.history(d.url).isEmpty,"重命名后保留版本历史")
        app.duplicate(d)
        await settle()
        guard let copy = app.active,copy !== d else {throw FileFailure("副本创建失败")}
        check(copy.text == d.text,"建立文稿副本")
        let url = copy.url
        app.trash(copy.url)
        check(!app.fm.fileExists(atPath:url.path) && app.toast?.action != nil,"隔离移除及撤销入口")
        app.toast?.action?()
        await settle()
        check(app.fm.fileExists(atPath:url.path) && app.active?.url == url,"撤销移除恢复文稿")
    }
    func edgeCases() async throws {
        func makeFile(_ name:String,_ text:String) throws -> URL {
            let url = folder.appendingPathComponent(name)
            try app.fm.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
            try text.write(to:url,atomically:true,encoding:.utf8)
            return url
        }
        let a = try makeFile("甲/README.md","甲")
        let b = try makeFile("乙/README.md","乙")
        let other = try makeFile("乙/README.txt","乙的说明")
        let png = folder.appendingPathComponent("照片.png")
        guard let sample = try app.fm.subpathsOfDirectory(atPath:app.library.files.path).first(where:{$0.hasSuffix(".png")}) else {throw FileFailure("没有示例图片")}
        try app.fm.copyItem(at:app.library.files.appendingPathComponent(sample),to:png)
        guard let first = app.open(a,mode:.edit) else { throw FileFailure("无法打开第一篇文稿") }
        await settle(0.5)
        guard let editor = first.editor else {throw FileFailure("缺少拖放编辑器")}
        let pendingDrop = DocumentDrop(first)
        editor.drop([b,png])
        await settle(0.55)
        guard let second = app.active,second.url == b else {throw FileFailure("未能打开第二篇文稿")}
        let names = try app.fm.contentsOfDirectory(atPath:a.deletingLastPathComponent().appendingPathComponent("assets").path)
        check(names.count == 1 && first.text.contains("![照片](assets/"+names[0]+")") && second.text=="乙" && !second.dirty,"文稿、图片混合拖入时链接和资源均交给原目标")
        first.undo.undo()
        check(first.text=="甲" && second.text=="乙","后台撤销不影响当前文稿")
        pendingDrop.accept([png],in:app)
        check(first.text=="甲" && second.text=="乙","丢弃跨版本的异步拖入")
        let background = DocumentDrop(first)
        background.accept([png,b],in:app)
        check(first.text.contains("![照片](assets/") && second.text=="乙","先图片后文稿且中途切页仍插入原文稿")
        first.undo.undo()
        let beforeOrder = app.docs.map(\.id)
        check(app.moveTab(second.id,to:first.id) && app.active===second && app.docs.map(\.id) != beforeOrder,"提交标签拖放保留当前文稿")
        check(app.moveTab(second.id,to:first.id) && app.docs.map(\.id)==beforeOrder,"标签支持双向移动")
        check(!app.moveTab(UUID(),to:first.id) && app.docs.map(\.id)==beforeOrder,"无效拖放不改变顺序")
        check(app.tabTitle(first)=="README · 甲" && app.tabTitle(second)=="README · 乙","同名文稿采用最短上级目录")
        guard let txt = app.open(other,mode:.edit) else {throw FileFailure("未能打开纯文本")}
        check(app.tabTitle(txt)=="README.txt" && app.tabTitle(second)=="README.md · 乙","同名不同扩展名保留后缀")
        app.close(txt)
        app.activate(first)
        await settle(0.5)
        app.beginFind(replace:true)
        first.query = "甲"
        first.replacement = "丙"
        await settle()
        check(first.resultText=="1 / 1","重载前查询有命中")
        _ = app.save(first,manual:false)
        try "乙甲".write(to:a,atomically:true,encoding:.utf8)
        app.checkDisk(first)
        await settle()
        first.editor?.replace(all:false)
        await settle()
        check(first.text=="乙丙","外部重载后单次替换按新位置写入")
        first.undo.undo()
        app.endFind()
        await settle()
        check(first.text=="乙甲","重载后首次替换可以撤销")
        app.setMode(.read)
        await settle(0.6)
        app.beginFind()
        first.query = "甲"
        await settle(0.45)
        app.beginFind(replace:true)
        first.query = "甲"
        await settle(0.55)
        app.replaceFound(all:false)
        await settle()
        check(first.text=="乙丙" && first.mode == .read && first.editor == nil,"从阅读查找展开替换后第一次操作有效且保留阅读模式")
        app.dismissFocus()
        await settle()
        let focused = try await evaluate(first,"document.activeElement.isContentEditable") as? Bool
        let responder = first.reader?.web?.window?.firstResponder as? NSView
        let owned = first.reader?.web.map{web in responder === web || responder?.isDescendant(of:web) == true}
        check(!first.findShown && owned == true && focused == true,"关闭查找归还阅读页正文焦点")
        app.textChanged(second,"乙草稿")
        let draft = app.library.draftURL(for:b)
        try app.fm.createDirectory(at:draft,withIntermediateDirectories:true)
        check(!app.flush(second) && second.needsAttention && !second.draftSaved,"后台保存失败显示警告")
        app.close(second)
        check(app.docs.contains(where:{$0 === second}),"无法保留草稿时阻止关闭")
        try app.fm.removeItem(at:draft)
        app.retrySave(second)
        try check(!second.needsAttention && second.saveStatus=="草稿已保存" && app.library.readDraft(b)?.text=="乙草稿" &&
                  (try String(contentsOf:b,encoding:.utf8))=="乙","重试草稿只写草稿，不改动外部原件")
        try "乙磁盘".write(to:b,atomically:true,encoding:.utf8)
        check(!app.save(second) && app.active === first && app.conflictTarget === second && second.saveStatus=="版本冲突","处理后台冲突时绑定原文稿")
        await settle()
        app.openFromSystem([other])
        check(app.active === first,"系统打开请求在冲突处理中排队")
        app.modal = nil
        await settle(0.6)
        check(app.active?.url == other && app.conflictTarget==nil && first.text=="乙丙","关闭面板后处理挂起请求，原文稿保持不变")
        if let t = app.active,t.url==other {app.close(t)}
        app.keepDisk(second)
        app.textChanged(second,"保留乙")
        app.close(second)
        check(app.tabTitle(first)=="README","不再重名时恢复短标题")
        app.renameTarget = b
        try app.rename("更名")
        let new = b.deletingLastPathComponent().appendingPathComponent("更名.md")
        app.reopenTab()
        await settle()
        check(app.active?.url == new && app.active?.text=="保留乙" && !app.library.hasDraft(b),"已关闭的草稿随文件迁移，重新打开时恢复")
        if let item = app.active,item.url==new {app.close(item)}
        try app.fm.moveItem(at:new,to:new.deletingLastPathComponent().appendingPathComponent("外部移走.md"))
        let source = try makeFile("乙/源.md","磁盘源")
        guard let pending = app.open(source,mode:.edit) else {throw FileFailure("无法创建待改名文稿")}
        app.textChanged(pending,"源草稿")
        _ = app.flush(pending)
        app.renameTarget = source
        var rejected=false
        do {try app.rename("更名")} catch {rejected=true}
        check(rejected && app.library.readDraft(source)?.text=="源草稿" && app.library.readDraft(new)?.text=="保留乙","目标原件已移走也不覆盖两份本地草稿")
        let combining = try makeFile("编码/组合.md","é")
        guard let letter = app.open(combining,mode:.edit) else {throw FileFailure("组合文稿未打开")}
        await settle(0.55)
        app.applyBuffer(letter,edit:.literal("e\u{301}",range:NSRange(location:0,length:1)))
        check(letter.dirty && letter.text.utf16.count==2 && letter.selection.location==2,"规范等价字符变更仍准确记录码元与光标")
        letter.undo.undo()
        check(letter.text.utf16.count==1 && letter.text.utf16.first==0xe9,"撤销恢复原始组合形式")
        let crlf = try makeFile("编码/换行.md","甲\r\n乙")
        guard let newline = app.open(crlf,mode:.edit) else {throw FileFailure("换行文稿未打开")}
        await settle(0.55)
        app.copy("\r\n丙")
        newline.editor?.select(.init(location:3,length:0))
        newline.editor?.view.paste(nil)
        await settle(0.25)
        try check(newline.index.lineStarts.count==3 && app.save(newline) && (try String(contentsOf:crlf,encoding:.utf8))=="甲\r\n乙\r\n丙","原生编辑器输入 CRLF 后索引与磁盘一致")
        app.textChanged(newline,"甲\0乙")
        try check(!app.save(newline,manual:false) && newline.needsAttention && newline.writeIssue != nil && (try String(contentsOf:crlf,encoding:.utf8))=="甲\r\n乙\r\n丙","有空字符时原件写入失败，保留可恢复内容")
        app.textChanged(newline,"甲乙")
        app.retrySave(newline)
        try check(!newline.hasEdits && (try String(contentsOf:crlf,encoding:.utf8))=="甲乙","原件写入失败修正后重试，清除标签警告")
    }
    func sharedFormatting() async throws {
        let paper = app.prefs.paper
        app.prefs.paper = .dark
        defer { app.prefs.paper = paper }
        let original = "# 我的手稿\n\n写作时，选中文字就能直接调整格式。\n\n\n\n下一段保留原来的位置。"
        let url = folder.appendingPathComponent("阅读工具栏.md")
        try original.write(to:url,atomically:true,encoding:.utf8)
        guard let d = app.open(url,mode:.read) else { throw FileFailure("无法打开阅读工具栏样本") }
        await settle()
        func select() async throws {
            _ = try await evaluate(d,"""
            (()=>{const el=document.querySelector('p [data-write]')
              el.focus()
              getSelection().setBaseAndExtent(el.firstChild,4,el.firstChild,8)
              return true})()
            """)
            await settle(0.2)
        }
        try await select()
        let contrast = try await evaluate(d,"""
        getComputedStyle(document.documentElement).backgroundColor==='rgb(32, 30, 30)' &&
        getComputedStyle(document.querySelector('h1')).color===getComputedStyle(document.querySelector('p')).color
        """) as? Bool
        check(contrast == true,"深色阅读首次排版时背景和正文同步配色")
        let expected = (original as NSString).range(of:"选中文字")
        check(d.selection==expected && (d.readingAnchor?.width ?? 0)>0,"阅读选区映射到原文，原生工具栏获取选区位置")
        if let win=d.reader?.web?.window {
            await Capture.window(win,name:"共用工具栏",root:folder,app:app)
        }
        app.format(.bold)
        await settle()
        let current = try await evaluate(d,"getSelection().toString()") as? String
        check(current=="选中文字" && d.text.contains("**选中文字**") && d.readingStyles?.contains("strong")==true && d.readingAnchor != nil,"工具栏加粗后保留选区和按钮状态")
        app.format(.bold)
        await settle()
        check(d.text==original && d.mode == .read,"再次点击粗体还原文字及空段")
        app.format(.heading(2))
        await settle()
        check(d.mode == .read && d.text==original.replacingOccurrences(of:"写作时",with:"## 写作时"),"共用标题菜单在阅读页转换整段")
        let selectedTitle = try await evaluate(d,"getSelection().toString()") as? String
        check(selectedTitle=="选中文字","转换标题后保留原来的文字选区")
        d.undo.undo()
        await settle()
        check(d.text==original && d.mode == .read,"撤销标题留在阅读页")
        for (command,marker) in [(EditAction.list,"- "),(.ordered,"1. "),(.task,"- [ ] "),(.quote,"> ")] {
            try await select()
            app.format(command)
            await settle(0.22)
            check(d.mode == .read && d.text==original.replacingOccurrences(of:"写作时",with:marker+"写作时"),"阅读工具栏转换段落 \(marker)")
            d.undo.undo()
            await settle(0.22)
        }
        let escaped = "\\#\\# 不改"
        let heading = MarkdownEdit.apply(.heading(2),text:escaped,selection:.init(location:5,length:2),reading:true)
        check(heading.applying(escaped)=="## 不改","主动选择二级标题可修复旧版转义行")
        try await select()
        app.format(.code)
        await settle()
        check(d.text==original.replacingOccurrences(of:"选中文字",with:"`选中文字`") && d.mode == .read,"行内代码仅替换选区")
        d.undo.undo()
        await settle()
        try await select()
        app.askLink()
        check(app.newLinkText=="选中文字","链接面板预填阅读选区")
        app.modal = nil
        app.format(.link("选中文字","./draft.md"))
        await settle()
        check(d.mode == .read && d.text==original.replacingOccurrences(of:"选中文字",with:"[选中文字](./draft.md)"),"链接确认保留原段其余文字")
        d.undo.undo()
        await settle()
        _ = try await evaluate(d,"""
        (()=>{const el=document.querySelectorAll('p [data-write]')[1]
          el.focus()
          getSelection().collapse(el,0)
          for(const ch of ['#','#',' ','不改']){
            document.activeElement.dispatchEvent(new InputEvent('beforeinput',{inputType:'insertText',data:ch,bubbles:true,cancelable:true}))
          }
          return true})()
        """)
        await settle()
        let title=try await evaluate(d,"document.querySelector('h2')?.textContent") as? String
        check(title=="不改" && d.text==original.replacingOccurrences(of:"\n\n\n\n",with:"\n\n## 不改\n\n") && d.mode == .read,"原生阅读页直接输入二级标题，空段前后内容不变")
        try check(app.save(d) && (try String(contentsOf:url,encoding:.utf8))==d.text,"保存保留手写 Markdown 语法")
    }

    func visualWriting() async throws {
        let old = app.prefs.openMode
        defer { app.prefs.openMode = old }
        app.prefs.openMode = .read
        app.newDocument(name:"阅读模式写作")
        await settle(0.7)
        guard let d = app.active, let web = d.reader?.web, let window = web.window else {
            throw FileFailure("没有打开阅读模式")
        }
        let focused = try await evaluate(d,"document.activeElement.isContentEditable") as? Bool
        let view = window.firstResponder as? NSView
        check(d.mode == .read && d.editor == nil && focused == true && (view === web || view?.isDescendant(of:web) == true),
              "新建空白页后原生键盘焦点和网页插入点都在正文")
        check(!d.undo.canUndo && d.text.isEmpty && !d.dirty,"占位提示不写入正文或历史")
        await Capture.window(window,name:"阅读空白页",root:folder,app:app)
        func type(_ text:String) async throws {
            let values = try JSONEncoder().encode(text.map{String($0)})
            _ = try await evaluate(d,"""
            (()=>{for (const data of \(String(decoding:values,as:UTF8.self))) {
               document.activeElement.dispatchEvent(new InputEvent('beforeinput',{
                 inputType:'insertText',data,bubbles:true,cancelable:true}))
            }return true})()
            """)
            await settle(0.18)
        }
        try await type("- ")
        check(d.text == "- " && d.undo.canUndo,"空文稿直接输入列表标记")
        app.performHistory(redo:false)
        await settle()
        let literal = try await evaluate(d,"document.activeElement.textContent") as? String
        check(d.text == "\\- " && literal == "- " && d.mode == .read,"撤销只恢复列表符号和空格，保留焦点")
        app.performHistory(redo:false)
        await settle()
        let blankAgain = try await evaluate(d,"document.activeElement.isContentEditable && !document.querySelector('li')") as? Bool
        check(d.text.isEmpty && blankAgain == true,"再次撤销回到可写空白页，不留下空列表")
        app.performHistory(redo:true)
        await settle()
        check(d.text == "\\- ","首次重做只恢复字面输入")
        app.performHistory(redo:true)
        await settle()
        try await type("复查中文输入")
        check(d.text == "- 复查中文输入","重做自动转换后可以接着写")
        try check(app.save(d) && (try String(contentsOf:d.url,encoding:.utf8)) == d.text,"阅读页输入与保存原文一致")
        _ = try await evaluate(d,"window.paperAPI.endEdit()")
        await settle()
        app.format(.bold)
        await settle()
        try await type("正确")
        check(d.mode == .read && d.text == "- 复查中文输入**正确**","正文失焦后原生粗体命令仍可在阅读页接着输入")
        app.beginFind(replace:true)
        d.query = "正确"
        d.replacement = "完成"
        await settle()
        app.replaceFound(all:true)
        await settle()
        check(d.mode == .read && d.findShown && d.replaceShown && d.text == "- 复查中文输入**完成**",
              "阅读模式查找替换保留现有粗体")
        app.endFind()
        d.undo.undo()
        await settle()
        check(d.text == "- 复查中文输入**正确**","原生一次撤销阅读替换")
        guard app.pasteboard.name != .general,
              let image = try app.fm.subpathsOfDirectory(atPath:app.library.files.path).first(where:{$0.hasSuffix(".png")}) else {
            throw FileFailure("缺少隔离剪贴板或本地图片")
        }
        let picture = app.library.files.appendingPathComponent(image)
        _ = try await evaluate(d,"window.paperAPI.endEdit()")
        await settle()
        let prior = d.text
        DocumentDrop(d).accept([picture],in:app)
        await settle(0.5)
        let rendered = try await evaluate(d,"document.querySelector('img')?.naturalWidth") as? Int
        check(d.text.hasPrefix(prior+"\n\n![") && (rendered ?? 0)>0 && d.mode == .read,"阅读页拖入图片可见，未选中正文时追加到文末")
        d.undo.undo()
        await settle()
        check(d.text==prior,"阅读图片插入可撤销")
        app.pasteboard.clearContents()
        app.pasteboard.setData(try Data(contentsOf:picture),forType:.png)
        app.pasteImage(to:d)
        await settle(0.45)
        check(d.text.contains("![图片](assets/") && d.mode == .read,"隔离剪贴板图片直接插入阅读页")
        d.undo.undo()
        await settle()
        app.newDocument(name:"插入内容")
        await settle(0.62)
        if let blank = app.active {
            _ = try await evaluate(blank,"document.activeElement.dispatchEvent(new InputEvent('beforeinput',{inputType:'insertText',data:'/',bubbles:true,cancelable:true}))")
            await settle()
            let open = try await evaluate(blank,"!!document.querySelector('.reading-tools:not([hidden])')") as? Bool
            check(open == true,"空白页可直接调出快速插入")
            await Capture.window(window,name:"阅读插入",root:folder,app:app)
            _ = try await evaluate(blank,"""
            (()=>{
                document.activeElement.dispatchEvent(new InputEvent('beforeinput',{inputType:'insertText',data:'链接',bubbles:true,cancelable:true}))
                document.activeElement.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true,cancelable:true}))
                return true
            })()
            """)
            await settle()
            check(app.modal == .link && app.newLinkText.isEmpty && blank.text == "/链接","斜杠链接命令打开原生面板，暂不改文稿")
            app.modal = nil
            await settle()
            check(blank.text == "/链接" && blank.mode == .read,"取消插入保留原输入")
            app.format(.link("示例","./test.md"))
            await settle()
            check(blank.text == "[示例](./test.md)" && blank.mode == .read,"确认链接只替换命令文字")
        }
    }
    func readingEdits() async throws {
        let url = folder.appendingPathComponent("阅读编辑.md")
        let original = "**A****B**\r\n\r\n[链接](./doc.md)\r\n"
        try original.write(to:url,atomically:true,encoding:.utf8)
        guard let d = app.open(url,mode:.read) else {throw FileFailure("无法打开阅读编辑样本")}
        await settle()
        let focus = """
        (() => {
          const span=document.querySelector('[contenteditable=true]')
          span.focus()
          const node=span.querySelector('strong').firstChild
          getSelection().setBaseAndExtent(node,node.length,node,node.length)
          return span.textContent
        })()
        """
        let visible = try await evaluate(d,focus) as? String
        await settle(0.08)
        check(visible=="AB" && d.readingStyles?.contains("strong")==true,"阅读时相邻粗体连续显示，光标继承粗体")
        if let win = d.reader?.web?.window {
            await Capture.window(win,name:"阅读编辑",root:folder,app:app)
        }
        let type = """
        (() => {
          const el=document.activeElement
          el.dispatchEvent(new InputEvent("beforeinput",{bubbles:true,cancelable:true,inputType:"insertText",data:"字"}))
          return el.innerText
        })()
        """
        let inserted = try await evaluate(d,type) as? String
        await settle(0.08)
        let tail = "\n\n[链接](./doc.md)\n"
        check(d.mode == .read && d.dirty && d.text=="**AB字**"+tail && inserted=="AB字","阅读输入立即同步原文，链接地址不变")
        app.format(.bold)
        await settle(0.08)
        _ = try await evaluate(d,type)
        await settle(0.08)
        let edited = "**AB字**字"+tail
        check(d.mode == .read && d.text==edited && d.readingStyles?.isEmpty==true,"原生粗体命令结束格式，继续输入普通字")
        await settle(0.58)
        try check(d.draftSaved && app.library.readDraft(url)?.text==edited && String(contentsOf:url,encoding:.utf8)==original,"光标留在阅读页时已保存草稿，外部原件不变")
        d.undo.undo()
        await settle()
        let afterUndo = try await evaluate(d,"document.querySelector('strong').textContent") as? String
        check(d.text=="**AB字**"+tail && afterUndo=="AB字","阅读撤销恢复粗体和原文")
        d.undo.redo()
        await settle()
        check(d.text==edited && d.selection.location==8,"阅读重做恢复文本和源码光标")
        app.setMode(.split)
        await settle()
        let split = try await evaluate(d,"document.querySelectorAll('[contenteditable]').length") as? Int
        check(d.editor?.view?.string==edited && split==0,"切到分屏后原文一致，预览不重复接收编辑")
        app.setMode(.read)
        await settle()
        _ = try await evaluate(d,focus)
        _ = try await evaluate(d,type)
        await settle(0.05)
        let latest = "**AB字字**字"+tail
        app.close(d)
        guard let reopened=app.open(url,mode:.read) else {throw FileFailure("无法恢复阅读草稿")}
        await settle()
        check(reopened.text==latest && reopened.dirty,"输入后立即关闭标签，从草稿恢复最近一次输入")
        let disk = latest.replacingOccurrences(of:"\n",with:"\r\n")
        try check(app.save(reopened) && String(contentsOf:url,encoding:.utf8)==disk,"手动保存保留原文件 CRLF 换行")
        guard let bridge = reopened.reader else {throw FileFailure("阅读视图未就绪")}
        for (version,seq,old,label) in [(-1,1,"*","忽略过期页面的编辑消息"),(0,2,"*","拒绝跳号的编辑消息"),(0,1,"错","拒绝与原文不匹配的替换")] {
            let token=bridge.testRenderVersion + version
            _ = try await evaluate(reopened,"""
            window.webkit.messageHandlers.documentEvent.postMessage({
              type:"readEdit",version:\(token),sequence:\(seq),location:0,old:"\(old)",value:"替",previous:0,caret:1
            });true
            """)
            await settle(0.15)
            check(reopened.text==latest && !reopened.dirty,label)
        }
        _ = try await evaluate(reopened,focus)
        _ = try await evaluate(reopened,type)
        await settle(0.05)
        try "其他程序的版本".write(to:url,atomically:true,encoding:.utf8)
        app.checkDisk(reopened)
        try check(reopened.conflict && !app.save(reopened,manual:false) && String(contentsOf:url,encoding:.utf8)=="其他程序的版本","外部文件冲突时拒绝覆盖磁盘版本")
        app.close(reopened)
        check(app.library.readDraft(url)?.text=="**AB字字字**字"+tail,"冲突时保留本地阅读草稿")
    }
    func readingBreaks() async throws {
        let url=folder.appendingPathComponent("段落与换行.md")
        try "你好。".write(to:url,atomically:true,encoding:.utf8)
        guard let d=app.open(url,mode:.read) else {throw FileFailure("无法打开换行样本")}
        await settle()
        _ = try await evaluate(d,"""
        const t=document.querySelector('[data-write]')
        t.focus()
        getSelection().collapse(t.firstChild,3)
        window.testKey=(key,shiftKey=false)=>document.activeElement.dispatchEvent(
          new KeyboardEvent('keydown',{key,shiftKey,bubbles:true,cancelable:true}))
        window.testInput=(inputType,data=null)=>document.activeElement.dispatchEvent(
          new InputEvent('beforeinput',{inputType,data,bubbles:true,cancelable:true}))
        true
        """)
        for soft in [true,false] {
            let gap=soft ? "  \n" : "\n\n"
            let kind=soft ? "软回车" : "硬回车"
            let blocks=try await evaluate(d,"testKey('Enter',\(soft)); document.querySelectorAll('#paper > p').length") as? Int
            await settle(0.08)
            check(blocks==(soft ? 1 : 2) && d.text=="你好。"+gap && d.selection.location==3+gap.utf16.count,"\(kind)即时更新段落和源码光标")
            _ = try await evaluate(d,"testInput('insertText','甲');true")
            await settle(0.08)
            check(d.text=="你好。"+gap+"甲","\(kind)后输入新文字")
            d.undo.undo()
            await settle()
            let isEmpty=try await evaluate(d,"document.activeElement.isContentEditable && !document.activeElement.textContent") as? Bool
            check(d.text=="你好。"+gap && isEmpty==true,"\(kind)撤销文字后光标停在空行")
            _ = try await evaluate(d,"testKey('Backspace');true")
            await settle(0.06)
            check(d.text=="你好。" && d.selection.location==3,"\(kind)一次退格移除整个分隔符")
            let rendered = try await evaluate(d,"testInput('deleteContentBackward');document.activeElement.textContent") as? String
            // DOM editing is synchronous. The corresponding native edit arrives via WKScriptMessage.
            for _ in 0..<40 {
                if d.text == "你好" {break}
                await settle(0.015)
            }
            check(rendered=="你好" && d.text=="你好" && d.selection.location==2,"\(kind)再退格一次即删除句号")
            d.undo.undo()
            await settle()
        }
        app.close(d)
    }

    func listBackspace() async throws {
        let url=folder.appendingPathComponent("列表退格.md")
        let original="- 上文。同样，后文"
        let split="- 上文。\n- 同样，后文"
        let plain="- 上文。\n\n同样，后文"
        let plainAt=(plain as NSString).range(of:"同样").location
        let splitAt=(split as NSString).range(of:"同样").location
        try original.write(to:url,atomically:true,encoding:.utf8)
        guard let d=app.open(url,mode:.read) else {throw FileFailure("列表退格样本未打开")}
        await settle()
        let cursor=try await evaluate(d,"""
        (() => {
          const t=document.querySelector('li [data-write]')
          t.focus()
          getSelection().collapse(t.firstChild,3)
          for(const key of ['Enter','Backspace'])
            document.activeElement.dispatchEvent(new KeyboardEvent('keydown',{key,bubbles:true,cancelable:true}))
          return document.activeElement.matches('#paper > p > [data-write]') && getSelection().anchorOffset===0
        })()
        """) as? Bool
        await settle()
        check(cursor==true && d.text==plain && d.selection.location==plainAt,"列表项拆开后退格仅取消圆点，光标仍在首字前")
        d.undo.undo()
        await settle()
        check(d.text==split && d.selection.location==splitAt,"一次撤销恢复第二个列表标记和光标")
        d.undo.redo()
        await settle()
        check(d.text==plain && d.selection.location==plainAt,"重做后仍是独立段落")
        d.undo.undo()
        await settle()
        app.setMode(.edit)
        await settle(0.7)
        guard let editor=d.editor else {throw FileFailure("源码列表样本未打开")}
        editor.select(.init(location:splitAt,length:0))
        editor.view.doCommand(by:#selector(NSResponder.deleteBackward(_:)))
        await settle()
        check(d.text==plain && editor.view.selectedRange().location==plainAt,"源码编辑时退格也只取消当前列表标记")
        d.undo.undo()
        await settle()
        check(d.text==split && editor.view.selectedRange().location==splitAt,"撤销后源码标记和插入位置一致")
        app.close(d)
    }

    func tabIndent() async throws {
        let url=folder.appendingPathComponent("Tab 缩进.md")
        let original="- 父\n- **乙丙**\n  - [x] 孙\n- 丁"
        let nested="- 父\n  - **乙丙**\n    - [x] 孙\n- 丁"
        let at=(original as NSString).range(of:"丙").location
        try original.write(to:url,atomically:true,encoding:.utf8)
        guard let d=app.open(url,mode:.read) else {throw FileFailure("未打开缩进样本")}
        await settle()
        let result=try await evaluate(d,"""
        (() => {
          const el=document.querySelector('li strong')
          el.closest('[data-write]').focus()
          getSelection().collapse(el.firstChild,1)
          document.activeElement.dispatchEvent(new KeyboardEvent('keydown',{key:'Tab',bubbles:true,cancelable:true}))
          return getSelection().anchorOffset===1 && !!document.activeElement.closest('li li') &&
             !!document.querySelector('li li li.task.done')
        })()
        """) as? Bool
        await settle()
        check(result==true && d.text==nested && d.selection.location==at+2,"阅读 Tab 保留粗体光标并带上任务子项")
        _ = try await evaluate(d,"document.activeElement.dispatchEvent(new KeyboardEvent('keydown',{key:'Tab',shiftKey:true,bubbles:true,cancelable:true}))")
        await settle()
        check(d.text==original && d.selection.location==at,"阅读 Shift+Tab 整组恢复")
        d.undo.undo()
        await settle()
        check(d.text==nested && d.selection.location==at+2,"撤销一次恢复缩进和光标")
        d.undo.redo()
        await settle()
        check(d.text==original && d.selection.location==at,"重做恢复整组反缩进")
        for mode in [DisplayMode.edit,.split] {
            app.setMode(mode)
            await settle(0.65)
            guard let editor=d.editor else {throw FileFailure("未打开源码缩进样本")}
            let sel=NSRange(location:at-1,length:2)
            editor.select(sel)
            editor.view.doCommand(by:#selector(NSResponder.insertTab(_:)))
            await settle(0.15)
            check(d.text==nested && editor.view.selectedRange()==NSRange(location:at+1,length:2),"\(mode) Tab 保留选区、文字和子项")
            editor.view.doCommand(by:#selector(NSResponder.insertBacktab(_:)))
            await settle(0.15)
            check(d.text==original && editor.view.selectedRange()==sel,"\(mode) Shift+Tab 保留选区并恢复层级")
        }
        app.close(d)
    }

    func preservedParagraphs() async throws {
        let url=folder.appendingPathComponent("空段回归.md")
        let title="## 从一篇文稿开始"
        let tail="按 `⌘N` 新建文稿。\n"
        let source=title+"\n\n"+tail
        let expected=title+String(repeating:"\n",count:6)+tail
        try source.write(to:url,atomically:true,encoding:.utf8)
        guard let d=app.open(url,mode:.read) else {throw FileFailure("无法打开空段样本")}
        await settle()
        let count="document.querySelectorAll('#paper > p > span:only-child > br:only-child').length"
        _ = try await evaluate(d,"""
        const title=document.querySelector('h2 span')
        title.focus()
        getSelection().collapse(title.firstChild,title.textContent.length)
        for(let i=0;i<2;i++) document.activeElement.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true,cancelable:true}))
        document.activeElement.blur()
        true
        """)
        await settle(0.65)
        let afterBlur=try await evaluate(d,count) as? Int
        check(afterBlur==2 && d.text==expected,"标题后连续回车，失去焦点并重排后保留两个空段")
        check(app.save(d),"保存含空段的文件")
        app.close(d)
        guard let reopened=app.open(url,mode:.read) else {throw FileFailure("无法重新打开空段样本")}
        await settle()
        let afterOpen=try await evaluate(reopened,count) as? Int
        check(afterOpen==2 && reopened.text==expected && !reopened.dirty,"重开后空段数量、位置与源码保持一致")
        _ = try await evaluate(reopened,"""
        const el=document.querySelectorAll('#paper > p > span')[1]
        el.focus()
        getSelection().collapse(el,0)
        el.dispatchEvent(new InputEvent('beforeinput',{inputType:'insertText',data:'补充',bubbles:true,cancelable:true}))
        true
        """)
        await settle(0.15)
        check(reopened.text==title+"\n\n\n\n补充\n\n"+tail,"第二个空段可以输入，前一个空段和后续内容不变")
        reopened.undo.undo()
        await settle()
        let restored=try await evaluate(reopened,count) as? Int
        check(restored==2 && reopened.text==expected,"撤销输入后恢复原来的空段")
        app.close(reopened)
    }

    func groupedTabs() async throws {
        let test=Workspace(library:Library(root:folder.appendingPathComponent("分组工作区")),samples:nil)
        var tabs=[Manuscript]()
        for i in 0..<5 {
            let url=folder.appendingPathComponent("标签\(i).md")
            try "第\(i)页".write(to:url,atomically:true,encoding:.utf8)
            guard let doc=test.open(url,mode:.read) else {throw FileFailure("无法打开分组样本")}
            tabs.append(doc)
        }
        let ids=tabs.map(\.id)
        func order()->[Int] {test.docs.compactMap {doc in ids.firstIndex(of:doc.id)}}
        guard let a=test.createGroup(for:ids[1],name:"项目",tint:0),
              let b=test.createGroup(for:ids[4],name:"参考",tint:2) else {throw FileFailure("无法创建分组")}
        check(test.placeTab(ids[3],relativeTo:a,at:.inside) && order()==[0,1,3,2,4],"拖到组名加入分组并保持相邻")
        check(test.placeTab(ids[2],relativeTo:ids[1],at:.inside) && order()==[0,1,2,3,4],"拖到组内标签中间插入")
        check(test.placeTab(ids[2],relativeTo:ids[0],at:.before) && order()==[2,0,1,3,4] && test.group(of:ids[2])==nil,"拖出分组成为普通标签")
        check(test.placeTab(a,relativeTo:b,at:.after) && order()==[2,0,4,1,3],"拖动组名整体排序，内部顺序不变")
        check(!test.placeTab(a,relativeTo:ids[1],at:.inside) && order()==[2,0,4,1,3],"拒绝拖到自己的成员中")
        test.editGroup(a,name:"写作",tint:4)
        test.toggleGroup(a)
        check(test.group(of:ids[1])?.folded==true && test.active === tabs[4],"收起分组不关闭文稿也不切换当前页")
        test.persist()
        let other=Workspace(library:test.library,samples:nil)
        other.launch()
        check(other.docs.map(\.url)==test.docs.map(\.url) && other.tabGroups.count==2 &&
              other.tabGroups.last?.name=="写作" && other.tabGroups.last?.tint==4 &&
              other.tabGroups.last?.folded==true && other.tabGroups.last?.members.count==2,"重新启动恢复标签顺序、分组、配色和折叠状态")
        test.activate(tabs[1])
        check(test.group(of:ids[1])?.folded==false,"切换到隐藏的标签时展开所在组")
        test.removeFromGroup(ids[1])
        check(order()==[2,0,4,3,1] && test.group(of:ids[1])==nil,"右键移出分组并保留文稿")
        test.close(tabs[3])
        check(test.tabGroups.count==1 && test.active===tabs[1],"关闭组内最后一页时只移除空组")
        test.dissolveGroup(b)
        check(test.tabGroups.isEmpty && order()==[2,0,4,1] && test.docs.allSatisfy{!$0.dirty},"取消分组不会修改或关闭文稿")
    }
    func readingSelection() async throws {
        let url=folder.appendingPathComponent("文档交互.md")
        let prompt="围栏代码会按语言高亮。长公式、流程图和时序图可以参考 "
        let first="# 技术文档\n\n"+prompt+"[[公式与图表]]。\n\n## 代码示例\n\n"
        let last="\n\n## 阅读提示\n\n最后一段文字。"
        let original=first+"```swift\nlet value = 1\n```"+last
        try original.write(to:url,atomically:true,encoding:.utf8)
        guard let d=app.open(url,mode:.read) else {throw FileFailure("无法打开交互样本")}
        await settle()
        guard let web=d.reader?.web else {throw FileFailure("没有阅读视图")}
        _ = try await evaluate(d,"""
        (()=>{const el=document.querySelector('p [data-write]')
        el.focus()
        getSelection().collapse(el.firstChild,2)
        return true})()
        """)
        web.selectAll(nil)
        await settle(0.12)
        let paragraph=try await evaluate(d,"getSelection().toString()") as? String
        check(paragraph==prompt+"公式与图表。","系统全选命令跨越双链并选到句号")
        web.selectAll(nil)
        await settle(0.12)
        let all=try await evaluate(d,"getSelection().toString()") as? String ?? ""
        check(all.contains("技术文档") && all.contains("let value = 1") && all.contains("最后一段文字。") && d.text==original && !d.dirty,"再次全选包括标题、代码和末段，保留原文")
        _ = try await evaluate(d,"""
        (()=>{document.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true}))
        const el=document.querySelector('pre code')
        el.focus()
        const r=document.createRange()
        r.selectNodeContents(el);r.collapse(false)
        getSelection().removeAllRanges();getSelection().addRange(r)
        el.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true,cancelable:true}))
        el.dispatchEvent(new InputEvent('beforeinput',{bubbles:true,cancelable:true,inputType:'insertText',data:'print("**文字**")'}))
        return true})()
        """)
        await settle(0.2)
        let code="let value = 1\nprint(\"**文字**\")"
        check(d.text==first+"```swift\n"+code+"\n```"+last && d.mode == .read,"原生阅读页编辑代码，保留语言标记和字面星号")
        web.selectAll(nil)
        await settle(0.12)
        let selected=try await evaluate(d,"getSelection().toString()") as? String
        check(selected==code,"代码块内首次全选只包含代码")
        d.undo.undo()
        await settle()
        check(d.text==first+"```swift\nlet value = 1\n\n```"+last,"撤销代码输入后保留换行")
        d.undo.undo()
        await settle()
        check(d.text==original,"再次撤销恢复完整代码块")
        app.close(d)
    }

    func layoutRecovery() async throws {
        guard let d = app.open(app.library.welcome,mode:.read) else {throw FileFailure("没有阅读文稿")}
        await settle(0.6)
        guard let reader=d.reader else {throw FileFailure("缺少阅读器")}
        let saved = d.text
        _ = try await evaluate(d,"window.paperAPI.load=()=>{};true")
        reader.layoutTimeout=1.4
        app.prefs.softBreaks.toggle()
        await settle(0.9)
        check(d.loading && !d.renderFailed,"无排版回执时有进度反馈")
        await settle(0.9)
        check(d.renderFailed && !d.loading && d.text==saved,"排版超时提供重试且原文完整")
        reader.layoutTimeout=12
        reader.retry()
        try await reader.waitForLayout()
        let header=try await evaluate(d,"document.querySelector('h1')?.innerText") as? String
        check(!d.renderFailed && !d.loading && header?.contains("OctoMark")==true && d.text==saved,"重新排版恢复正文且不改变源码")
    }
    func longDocument() async throws {
        let loc = folder.appendingPathComponent("长文.md")
        let lines = (1...320).map { "## 第 \($0) 节\n\n" + String(repeating:"城外的渡口，往南有林。",count:12) + "\n" }
        let text = lines.joined(separator:"\n")
        try text.write(to:loc,atomically:true,encoding:.utf8)
        guard let long = app.open(loc,mode:.read) else {throw FileFailure("长文打开失败")}
        await settle(0.7)
        let total = try await evaluate(long,"document.querySelectorAll('h2').length") as? Int
        check(total == 320 && long.index.headings.count == 320,"长文排版与大纲标题数量一致")
        long.jump(line:540,select:true)
        await settle(0.4)
        let line = try await evaluate(long,"paperAPI.position().line") as? Int ?? 0
        check(abs(line-540)<=1,"长文按源行跳转")
        app.setMode(.edit)
        await settle(0.75)
        check((long.editor?.scrollView?.documentVisibleRect.minY ?? 0)>1000,"长文切回编辑保留位置")
        app.setMode(.read)
        await settle(0.7)
        let back = try await evaluate(long,"paperAPI.position().line") as? Int ?? 0
        check(abs(back-540)<=1,"长文往返切换不漂移")
        app.close(long)
    }
    func files(_ welcome:Manuscript) async throws {
        let url = folder.appendingPathComponent("外部文稿.md")
        let original = "# 原文件\n\n未改动\n"
        try original.write(to:url,atomically:true,encoding:.utf8)
        app.start([url,url])
        await settle(0.5)
        guard let d = app.active, d.url.path == url.path else {throw FileFailure("打开外部文件失败")}
        check(app.docs.filter{$0.url.path==url.path}.count == 1,"重复打开同一文件只保留一个标签")
        let local = "# 本地\n\n草稿内容"
        app.textChanged(d,local)
        await settle(0.75)
        try check((try String(contentsOf:url,encoding:.utf8)) == original && app.library.readDraft(url)?.text == local,"外部文件只保存本机草稿")
        app.close(d)
        await settle(0.25)
        app.reopenTab()
        guard let copy = app.active,copy.url.path == url.path else {throw FileFailure("无法重开草稿")}
        check(app.closedTabs.isEmpty,"恢复关闭的标签页并移出关闭记录")
        check(copy.text == local && copy.dirty,"重开外部文件恢复未写回草稿")
        let conflict = "# 外部应用的修改\n"
        try conflict.write(to:url,atomically:true,encoding:.utf8)
        let ok = app.save(copy,manual:false)
        try check(!ok && copy.conflict && (try String(contentsOf:url,encoding:.utf8)) == conflict,"检测外部改动并阻止覆盖")
        app.keepDisk(copy)
        check(!copy.dirty && copy.text == conflict && !copy.conflict,"载入磁盘版")
        let versions = app.library.history(url)
        try check(!versions.isEmpty && (try String(contentsOf:versions[0].url,encoding:.utf8)) == local,"解决冲突前留存本地版本")
        app.restore(copy,text:local)
        check(copy.text == local && copy.dirty,"恢复指定版本")
        let saved = app.save(copy)
        try check(saved && (try String(contentsOf:url,encoding:.utf8)) == local && app.library.readDraft(url) == nil,"手动保存后清理草稿")
        app.activate(welcome)
        welcome.jump(line:12)
        app.persist()
        let shelf = try app.library.readShelf()
        check(shelf.positions[welcome.url.path]?.line == 12 && shelf.active == welcome.url.path,"记住标签和阅读位置")
    }
}
#endif
