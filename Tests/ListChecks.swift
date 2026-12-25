#if OCTOMARK_QA
import AppKit

import SwiftUI

// SwiftUI button frames are located only inside this process and test window.
// No system accessibility permissions or global mouse events are needed.
final class RowMarker:NSView {
    var ref=""
    override func hitTest(_ point:NSPoint)->NSView? {nil}
}
struct TestRow:NSViewRepresentable {
    let id:String
    func makeNSView(context:Context)->RowMarker { RowMarker() }
    func updateNSView(_ view:RowMarker,context:Context) {view.ref=id}
}

@MainActor extension Integration {
    func point(_ id:String,in win:NSWindow) throws -> NSPoint {
        func find(_ node:NSView) -> RowMarker? {
            if let marker=node as? RowMarker,marker.ref==id {return marker}
            for child in node.subviews {
                if let marker=find(child) {return marker}
            }
            return nil
        }
        guard let root=win.contentView,let marker=find(root),!marker.bounds.isEmpty else {
            throw FileFailure("找不到可用的列表行 "+id)
        }
        return marker.convert(.init(x:marker.bounds.midX,y:marker.bounds.midY),to:nil)
    }

    func click(_ id:String,in win:NSWindow,flags:NSEvent.ModifierFlags = []) async throws {
        // Sheet animation, asynchronous search and lazy row layout may finish
        // on different frames. Wait for the actual target, not the animation.
        for _ in 0..<40 {
            if (try? point(id,in:win)) != nil {break}
            await settle(0.05)
        }
        let p=try point(id,in:win)
        for kind in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
            guard let event=NSEvent.mouseEvent(with:kind,location:p,modifierFlags:flags,
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:win.windowNumber,
                context:nil,eventNumber:0,clickCount:1,pressure:kind == .leftMouseDown ? 1:0)
                else {throw FileFailure("无法创建点按事件")}
            NSApp.postEvent(event,atStart:false)
        }
        await settle(0.26)
    }
    func listKey(_ win:NSWindow,_ code:UInt16,_ text:String,_ flags:NSEvent.ModifierFlags = []) async throws {
        for type in [NSEvent.EventType.keyDown,.keyUp] {
            guard let event=NSEvent.keyEvent(with:type,location:.zero,modifierFlags:flags,
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:win.windowNumber,context:nil,
                characters:text,charactersIgnoringModifiers:text,isARepeat:false,keyCode:code)
                else {throw FileFailure("无法创建键盘事件")}
            if flags.contains(.command),!win.isKeyWindow {
                // Background test processes have no main menu to route keys.
                if type == .keyDown {
                    if let field=win.firstResponder as? NSTextView,text=="a" {field.selectAll(nil)}
                    else {_ = win.firstResponder?.performKeyEquivalent(with:event)}
                }
            } else {NSApp.postEvent(event,atStart:false)}
        }
        await settle(0.32)
    }
    func listDrag(_ source:String,to target:String,in win:NSWindow) async throws {
        let start=try point(source,in:win),end=try point(target,in:win)
        for i in 0...9 {
            let position=NSPoint(x:start.x+(end.x+20-start.x)*CGFloat(min(8,i))/8,y:start.y)
            let type:NSEvent.EventType = i==0 ? .leftMouseDown : i==9 ? .leftMouseUp : .leftMouseDragged
            guard let event=NSEvent.mouseEvent(with:type,location:position,modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:win.windowNumber,context:nil,
                eventNumber:1,clickCount:1,pressure:i==9 ? 0:1) else {throw FileFailure("无法创建拖动事件")}
            NSApp.postEvent(event,atStart:false)
            await settle(0.03)
        }
        await settle(0.38)
    }
    func listChecks() async throws {
        guard let win=NSApp.windows.first(where:{$0.canBecomeMain && $0.isVisible}) else {throw FileFailure("没有测试窗口")}
        win.setContentSize(.init(width:1330,height:826))
        win.center()
        let files=app.sidebarRows.filter{!$0.folder}
        guard files.count>=5 else {throw FileFailure("示例文稿不足")}
        for row in files.prefix(5) {app.open(row.url)}
        guard app.docs.count==5 else {throw FileFailure("打开标签页失败")}
        let docs=app.docs
        app.activate(docs[0])
        await settle(0.85)
        await Capture.window(win,name:"list-start",root:folder,app:app)
        await settle(0.5)
        let file=files.prefix(5).map{"sidebar.file."+$0.url.lastPathComponent}
        let tab=docs.map{"tab."+$0.id.uuidString}
        func side() -> [SidebarRow]? {
            ((win.firstResponder as? ListKeys)?.observed as? ListChoice<SidebarRow>)?.selected
        }
        func tabs() -> [UUID]? {
            ((win.firstResponder as? ListKeys)?.observed as? ListChoice<UUID>)?.selected
        }
        try await click(file[0],in:win)
        try await click(file[2],in:win,flags:.command)
        check(side()==[files[0],files[2]] && app.active === docs[0],"侧边栏 ⌘ 点选，不打开或切换文稿")
        await Capture.window(win,name:"multi-sidebar",root:folder,app:app)
        try await click(file[2],in:win,flags:.command)
        check(side()==[files[0]],"侧边栏再次 ⌘ 点击取消一项")
        try await click(file[4],in:win,flags:.shift)
        let visible=app.sidebarRows
        let range=visible.firstIndex(of:files[0])!...visible.firstIndex(of:files[4])!
        check(side()==Array(visible[range]) && app.active===docs[0],"侧边栏跨目录选中首尾和中间项")
        try await listKey(win,126,"\u{F700}",[.shift,.function,.numericPad])
        check(side()==Array(visible[range].dropLast()),"侧边栏 ⇧↑ 缩短选区")
        try await listKey(win,0,"a",.command)
        check(side()==visible,"⌘A 全选当前展开的侧边栏")
        try await listKey(win,8,"c",.command)
        check(app.pasteboard.string(forType:.string)==visible.map(\.path).joined(separator:"\n"),"⌘C 复制侧边栏路径")
        if let folder=visible.last(where:{$0.folder}) {
            app.toggleCollapsed(folder.path)
            await settle()
            check(side()==app.sidebarRows && app.sidebarRows.count<visible.count,"目录收起后排除隐藏子项")
            app.toggleCollapsed(folder.path)
            await settle()
            check((side()?.count ?? visible.count) < visible.count,"重新展开不会自动重新选中")
        } else {throw FileFailure("缺少目录样本")}
        check(FileTargets([files[1].url,files[0].url,files[1].url]).files==[files[1].url,files[0].url],"最近、星标和目录之间按路径去重")
        try await listKey(win,53,"\u{1B}")
        check(side()==nil,"Esc 退出侧边栏选择")
        try await inspectorSelection(in:win,doc:docs[0])
        try await click(tab[0],in:win)
        try await click(tab[3],in:win,flags:.command)
        check(tabs()==[docs[0].id,docs[3].id] && app.active===docs[0],"标签栏 ⌘ 点选保留当前文稿")
        try await click("tab.close."+docs[0].id.uuidString,in:win,flags:.command)
        check(tabs()==[docs[3].id] && app.docs.count==5,"⌘ 点击标签的关闭图标只取消选中，不误关")
        try await click(tab[1],in:win,flags:.shift)
        check(tabs()==docs[1...3].map(\.id),"标签栏反向 ⇧ 点击替换范围")
        await Capture.window(win,name:"multi-tabs",root:folder,app:app)
        try await click(tab[4],in:win,flags:[.command,.shift])
        check(tabs()==docs[1...4].map(\.id),"⌘⇧ 在原有选择上追加范围")
        try await click(tab[2],in:win)
        check(app.active === docs[2] && (tabs()==nil || tabs()==[docs[2].id]),"普通点按恢复单选并切换标签页")
        try await click(tab[0],in:win,flags:.command)
        try await listKey(win,124,"\u{F703}",[.function,.numericPad,.shift])
        check(tabs()==docs.prefix(2).map(\.id),"标签页 ⇧→ 连选")
        try await click(tab[1],in:win,flags:.command)
        try await click(tab[2],in:win,flags:.command)
        try await listDrag(tab[0],to:tab[4],in:win)
        check(app.docs.map(\.id)==[1,3,4,0,2].map{docs[$0].id} && app.active === docs[2],"拖动离散选中的标签页时保持原顺序")
        try await listKey(win,0,"a",.command)
        check(tabs()==app.docs.map(\.id),"标签页 ⌘A 全选")
        try await listKey(win,2,"d",.command)
        check(Set(app.favorites).isSuperset(of:docs.map(\.url.path)),"标签页 ⌘D 批量添加星标")
        try await click(tab[0],in:win)
        try await click(tab[2],in:win,flags:.command)
        try await listKey(win,13,"w",.command)
        check(Set(app.docs.map(\.id))==Set([1,3,4].map{docs[$0].id}),"标签页 ⌘W 只关闭选中项")
        try await fileLists(in:win)
        try await editorAndHistory(in:win)
        app.pasteboard.releaseGlobally()
    }
    private func editorAndHistory(in win:NSWindow) async throws {
        guard let doc=app.active,let other=app.docs.first(where:{$0 !== doc}) else {throw FileFailure("没有测试文稿")}
        app.setMode(.edit)
        await settle(0.5)
        guard let editor=doc.editor else {throw FileFailure("编辑区未载入")}
        try await click("tab."+other.id.uuidString,in:win,flags:.command)
        let tabs=(win.firstResponder as? ListKeys)?.observed as? ListChoice<UUID>
        check(tabs?.selected.count==2 && app.active===doc,"源码模式多选标签不换页")
        editor.focus()
        await settle()
        try await listKey(win,0,"a",.command)
        check(tabs?.value.engaged==false && editor.view.selectedRange().length==doc.text.utf16.count,"回到正文后 ⌘A 只选择文字")
        let original=doc.text
        for n in 1...4 {
            try app.library.archive(Data("# 测试版本 \(n)\n\n保存过的内容".utf8),for:doc.url,force:true)
        }
        let versions=app.library.history(doc.url)
        guard versions.count>=4 else {throw FileFailure("版本样本不足")}
        app.modal = .history
        await settle(0.65)
        guard let sheet=win.attachedSheet else {throw FileFailure("没有历史版本窗口")}
        let names=versions.map(\.url.lastPathComponent)
        try await click("history."+names[0],in:sheet)
        try await click("history."+names[3],in:sheet,flags:.command)
        func preview(_ index:Int) -> Bool {(try? point("history.preview."+names[index],in:sheet)) != nil}
        check(preview(0) && !preview(1) && preview(3),"版本历史 ⌘ 选中两项预览")
        try await click("history."+names[1],in:sheet,flags:.shift)
        check(preview(1) && preview(2) && preview(3),"版本历史 ⇧ 连选")
        await Capture.window(sheet,name:"multi-history",root:folder,app:app)
        try await click("history.restore",in:sheet)
        check(app.modal == .history && doc.text==original,"多选时无法恢复版本或覆盖当前文稿")
        app.modal=nil
        await settle()
    }
    private func fileLists(in win:NSWindow) async throws {
        let before=app.docs.map(\.id),urls=app.allURLs
        guard before.count==3,urls.count>=5 else {throw FileFailure("搜索前标签数量有误")}
        guard let group=app.createGroup(for:[before[2],before[0]],name:"查阅",tint:5) else {
            throw FileFailure("无法批量建组")
        }
        await settle()
        check(app.tabGroups.first?.members==[before[0],before[2]],"离散多选建组遵循标签页原顺序")
        try await click("tab."+before[1].uuidString,in:win)
        try await listKey(win,0,"a",.command)
        app.toggleGroup(group)
        await settle()
        let tabs=(win.firstResponder as? ListKeys)?.observed as? ListChoice<UUID>
        check(tabs?.selected==[before[1]],"折叠分组后选区不含隐藏的标签")
        app.removeFromGroups([before[0],before[2]])
        await settle()
        check(app.tabGroups.isEmpty && app.docs.map(\.id)==[before[0],before[2],before[1]],"整组移出不丢失标签")

        app.closeTabs(Set(before))
        await settle(0.6)
        let recents=Array(app.recent.prefix(5))
        guard recents.count>=4 else {throw FileFailure("最近打开样本不足")}
        let rows=recents.map{"recent."+URL(fileURLWithPath:$0).lastPathComponent}
        try await click(rows[3],in:win,flags:.command)
        try await click(rows[1],in:win,flags:.shift)
        let recent=(win.firstResponder as? ListKeys)?.observed as? ListChoice<String>
        check(recent?.selected==Array(recents[1...3]) && app.docs.isEmpty,"首页最近打开支持反向多选")
        try await listKey(win,36,"\r")
        await settle()
        check(app.docs.map(\.url.path)==Array(recents[1...3]),"最近打开回车仅打开所选文稿")
        app.closeTabs(Set(app.docs.map(\.id)))
        await settle()
        let files=app.allURLs
        app.modal = .search
        await settle(0.65)
        guard let sheet=win.attachedSheet else {throw FileFailure("没有搜索窗口")}
        try await click("search.0",in:sheet,flags:.command)
        try await click("search.3",in:sheet,flags:.command)
        let search=(sheet.firstResponder as? ListKeys)?.observed as? ListChoice<Int>
        check(search?.selected==[0,3] && app.docs.isEmpty && app.modal == .search,"搜索结果 ⌘ 点选不打开文稿或关闭窗口")
        try await click("search.1",in:sheet,flags:.shift)
        check(search?.selected==[1,2,3],"搜索结果 ⇧ 反向范围选择")
        try await listKey(sheet,36,"\r")
        await settle(0.55)
        check(app.modal==nil && app.docs.map(\.url.path)==files[1...3].map(\.path),"搜索结果回车只打开选中的文稿")
    }

    private func inspectorSelection(in win:NSWindow,doc:Manuscript) async throws {
        let headings=doc.index.outline,tasks=doc.index.tasks
        guard headings.count>=4,tasks.count>=3 else {throw FileFailure("需要多节、多任务文稿")}
        let headingIDs=headings.map{"outline.line.\($0.heading.line)"}
        let line=doc.visibleLine
        try await click(headingIDs[3],in:win,flags:.command)
        try await click(headingIDs[1],in:win,flags:.shift)
        let outline=(win.firstResponder as? ListKeys)?.observed as? ListChoice<String>
        let ids=headings[1...3].map(\.id)
        check(outline?.selected==ids && doc.visibleLine==line,"大纲反向连选，不移动正文")
        try await listKey(win,8,"c",.command)
        check(app.pasteboard.string(forType:.string)==doc.index.sections(Set(ids),in:doc.text),"⌘C 复制选中章节")
        try await click("outline.mode.1",in:win)
        await settle()
        let initial=doc.text
        try await click("task.check.\(tasks[1].id)",in:win,flags:.command)
        try await click("task.line.\(tasks[2].id)",in:win,flags:.shift)
        let choice=(win.firstResponder as? ListKeys)?.observed as? ListChoice<Int>
        let lines=tasks[1...2].map(\.line)
        check(choice?.selected==lines && doc.text==initial,"按住修饰键点击复选框或任务名只选中")
        try await listKey(win,8,"c",.command)
        check(app.pasteboard.string(forType:.string)==doc.index.taskSource(Set(lines),in:initial),"复制多条任务源码")
        try await listKey(win,49," ")
        check(doc.text==MarkdownEdit.toggle(initial,lines:Set(lines),checked:true)?.applying(initial),"空格批量勾选任务")
        app.performHistory(redo:false)
        await settle()
        check(doc.text==initial,"批量修改任务一次撤销还原")
        try await click("outline.mode.0",in:win)
        await settle()
    }
}
#endif
