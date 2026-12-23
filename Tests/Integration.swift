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
        if !ProcessInfo.processInfo.arguments.contains("--no-pdf") { try await export(d) }
        try await copyRichText(d)
        try await preview(d)
        try await editor()
        try await files(d)
        try await longDocument()
        try await edgeCases()
        try await layoutRecovery()
        print("TOTAL",successes,"passed",failures.count,"failed")
        if !failures.isEmpty {throw FileFailure(failures.joined(separator:" | "))}
        app.pasteboard.releaseGlobally()
        print("INTEGRATION PASS")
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
        first.editor?.replace(all:false)
        await settle()
        check(first.text=="乙丙" && first.mode == .edit,"从阅读查找展开替换后第一次操作有效")
        app.dismissFocus()
        await settle()
        check(!first.findShown && first.editor?.view.window?.firstResponder === first.editor?.view,"关闭查找归还原生编辑焦点")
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
