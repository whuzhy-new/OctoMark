#if OCTOMARK_QA
import AppKit
import WebKit

@MainActor extension Integration {
    func tableChecks() async throws {
        let url=folder.appendingPathComponent("项目排期.md")
        let original="""
        ## 项目排期

        | 模块 | 负责人 | 本周进展 | 完成度 |
        | :--- | :---: | --- | ---: |
        | **编辑器** | 陈言 | 快捷插入、拖动排序 | 85% |
        | 文档导出 | 周雨 | 支持 `PDF` 与 HTML | 95% |
        | 阅读模式 | 潘月 | 兼容引用、列表中的表格<br>优化单元格换行 | 70% |
        | 主题 | 李然 | [交互评审](https://example.com) | 60% |

        下一步，逐项核对交付范围。
        """
        try original.replacingOccurrences(of:"\n",with:"\r\n").write(to:url,atomically:true,encoding:.utf8)
        guard let doc=app.open(url,mode:.read) else {throw FileFailure("无法打开表格样本")}
        await settle(0.7)
        guard let web=doc.reader?.web,let win=web.window else {throw FileFailure("阅读表格窗口缺失")}
        win.makeFirstResponder(web)
        func js(_ script:String) async throws -> Bool {
            let value=try await evaluate(doc,"(()=>{"+script+"})()")
            await settle(0.2)
            return (value as? Bool)==true
        }
        func focusCell() async throws {
            let ok=try await js("""
            const host=document.querySelector('table').rows[2].cells[1].querySelector('[data-write]')
            host.focus({preventScroll:true})
            getSelection().collapse(host,0)
            return !!document.querySelector('.table-tools:not([hidden]) .col-grip:not([hidden])')
            """)
            check(ok,"打开旧文稿后可直接点进单元格")
        }
        func undo() async {
            app.performHistory(redo:false)
            await settle(0.48)
            check(doc.text==original,"单步撤销后原文一致")
        }
        try await focusCell()
        check(doc.selection.location==(original as NSString).range(of:"周雨").location,"原生选区定位到正确单元格")
        web.selectAll(nil);await settle(0.18)
        let cellSelected=try await js("return getSelection().toString()==='周雨'")
        check(cellSelected,"第一次全选只选中格内文字")
        web.selectAll(nil);await settle(0.18)
        let selected=try await js("""
          const r=getSelection().getRangeAt(0)
          return r.intersectsNode(document.querySelector('th')) &&
            r.intersectsNode(document.querySelector('tr:last-child td:last-child')) &&
            !r.intersectsNode(document.querySelector('h2'))
        """)
        check(selected,"第二次全选只选中表格")
        try await listKey(win,51,"\u{7F}")
        let withoutTable="## 项目排期\n\n下一步，逐项核对交付范围。"
        check(doc.text==withoutTable,"Delete 删除整张表格，保留前后段落")
        await undo()
        _=try await js("""
          document.activeElement.blur()
          getSelection().selectAllChildren(document.querySelector('.table-wrap'))
          return true
        """)
        try await listKey(win,117,"\u{F728}",.function)
        check(doc.text==withoutTable,"从外侧选中表格，向前删除也移除整张表")
        await undo()
        try await focusCell()
        await Capture.window(win,name:"表格操作",root:folder,app:app)
        let coords=try await evaluate(doc,"""
          (()=>{
            const from=document.querySelector('.col-grip').getBoundingClientRect()
            const target=document.querySelector('tr th:last-child').getBoundingClientRect()
            return [from.x+from.width/2,from.y+from.height/2,target.left-5]
          })()
        """)
        guard let points=coords as? [NSNumber],points.count==3 else {throw FileFailure("无法定位列手柄")}
        let x=points[0].doubleValue,y=points[1].doubleValue,end=points[2].doubleValue
        // The isolated app is in the background. Deliver only to its own web
        // view, so AppKit does not consume the first click activating a window.
        func columnEvent(_ kind:NSEvent.EventType,_ at:CGFloat) async throws {
            let p=web.convert(.init(x:at,y:web.isFlipped ? y:web.bounds.height-y),to:nil)
            guard let event=NSEvent.mouseEvent(with:kind,location:p,modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:win.windowNumber,context:nil,
                eventNumber:1,clickCount:1,pressure:kind == .leftMouseUp ? 0:1) else {throw FileFailure("无法创建表格拖动事件")}
            switch kind {
            case .leftMouseDown:web.mouseDown(with:event)
            case .leftMouseDragged:web.mouseDragged(with:event)
            case .leftMouseUp:web.mouseUp(with:event)
            default:break
            }
            await settle(0.05)
        }
        try await columnEvent(.leftMouseDown,x)
        for i in 1...8 {try await columnEvent(.leftMouseDragged,x+(end-x)*Double(i)/8)}
        let moving=try await js("""
          const card=document.querySelector('.table-drag-preview')
          const band=document.querySelector('.table-source').getBoundingClientRect()
          const line=document.querySelector('.table-marker').getBoundingClientRect()
          const last=document.querySelector('tr th:last-child').getBoundingClientRect()
          return !card.hidden && card.textContent==='共 1 列' && band.height===10 &&
            Math.abs(line.left+1-last.left)<1 && line.height>=last.height
        """)
        check(moving && doc.text==original,"原生拖动时显示列数、原位和落点，松手前不改文稿")
        // WebKit pauses animations at frame zero in a hidden QA window.
        // Capture the settled overlay after checking the actual drag above.
        let visible=try await js("""
          const ui=document.querySelector('.table-tools'),card=ui.querySelector('.table-drag-preview')
          if(document.hidden)for(const a of ui.getAnimations({subtree:true}))a.finish()
          return [ui,card].every(el=>getComputedStyle(el).opacity==='1' && el.getBoundingClientRect().width>0)
        """)
        check(visible,"拖动卡片与原位置高亮可见")
        let config=WKSnapshotConfiguration()
        config.rect=NSRect(x:0,y:0,width:web.bounds.width,height:min(web.bounds.height,430))
        let snap=try await web.takeSnapshot(configuration:config)
        Capture.writeImage(snap,at:folder.appendingPathComponent("表格拖动.png"))
        try await columnEvent(.leftMouseUp,end)
        await settle(0.35)
        check(doc.text.contains("| 模块 | 本周进展 | 负责人 | 完成度 |") &&
            doc.text.contains("| :--- | --- | :---: | ---: |"),"松手后按预览位置移动，列对齐一起移动")
        await undo()
        try await focusCell()
        for axis in ["row","col"] {
            let title=axis=="row" ? "插入行":"插入列"
            let preview=try await js("""
              const dot=document.querySelector('.\(axis)-dot[data-index="2"]')
              dot.dispatchEvent(new PointerEvent('pointerenter'))
              const box=document.querySelector('.table-wrap').getBoundingClientRect()
              const line=document.querySelector('.table-marker').getBoundingClientRect()
              return document.querySelector('.table-tip').textContent==='\(title)' &&
                Math.abs(\(axis=="row" ? "box.width-line.width":"box.height-line.height"))<1
            """)
            check(preview && doc.text==original,title+"悬停预览贯穿整表，不写入原文")
            _=try await js("document.querySelector('.table-between').click();return true")
            let focused=try await js("""
              const cell=document.activeElement.closest('td')
              return cell.cellIndex===\(axis=="row" ? 1:2) && cell.parentElement.rowIndex===2 && !cell.textContent
            """)
            check(focused && doc.text != original,title+"落在预览位置，原光标所在行或列保持不变")
            await undo()
            try await focusCell()
        }
        let opened=try await js("""
          document.querySelector('.col-grip').click()
          return document.querySelector('.table-menu [aria-checked=true]')?.dataset.action==='align-center'
        """)
        check(opened,"列手柄显示当前对齐")
        await Capture.window(win,name:"表格列菜单",root:folder,app:app)
        _=try await js("document.querySelector('[data-action=col-right]').click();return true")
        check(doc.text.contains("| 模块 | 负责人 |  | 本周进展 | 完成度 |"),"通过列菜单插入空列")
        check(doc.text.contains("表格<br>优化") && doc.text.contains("[交互评审](https://example.com)"),"原有换行与链接保留")
        let target=try await js("return document.activeElement.closest('td')?.cellIndex===2")
        check(target,"插入后可直接输入")
        await undo()
        app.performHistory(redo:true);await settle()
        check(doc.text.contains("| 模块 | 负责人 |  | 本周进展 |"),"重做恢复新列")
        await undo()
        try await focusCell()
        app.tableAction("row-below");await settle()
        check(doc.mode == .read && doc.text.contains("95% |\n|  |  |  |  |\n| 阅读模式"),"阅读模式下原生菜单在现有行后新增")
        await undo()
        try await focusCell()
        let menu=try await js("""
            const cell=document.querySelector('table').rows[2].cells[1]
            const r=cell.getBoundingClientRect()
            cell.dispatchEvent(new MouseEvent('contextmenu',{bubbles:true,cancelable:true,clientX:r.left+20,clientY:r.bottom}))
            return !!document.querySelector('.table-menu')
        """)
        check(menu,"右键单元格显示结构操作")
        _=try await js("document.querySelector('[data-action=row-delete]').click();return true")
        check(!doc.text.contains("周雨") && doc.text.contains("陈言") && doc.text.contains("潘月"),"右键只删除目标行")
        await undo()
        try await focusCell()
        app.modal = .table
        await settle(0.68)
        guard let sheet=win.attachedSheet else {throw FileFailure("没有表格插入窗口")}
        await Capture.window(sheet,name:"表格选格",root:folder,app:app)
        try await click("table.size.2.4",in:sheet)
        await settle(0.48)
        let inserted=try await js("const t=document.querySelectorAll('table');return t.length===2 && t[1].rows.length===2 && t[1].rows[0].cells.length===4")
        check(inserted && doc.text.contains("文档导出 | 周雨 | 支持"),"插入新表格时不切断已有表格，行数包含表头")
        await undo()
        try await focusCell()
        app.modal = .table
        await settle(0.65)
        guard let larger=win.attachedSheet else {throw FileFailure("没有自定义尺寸窗口")}
        for (label,text) in [("行数","12"),("列数","9")] {
            try await click("table."+label,in:larger)
            guard let field=larger.firstResponder as? NSTextView else {throw FileFailure("无法输入"+label)}
            field.insertText(text,replacementRange:NSRange(location:0,length:field.string.utf16.count))
            await settle(0.15)
        }
        try await listKey(larger,36,"\r")
        await settle(0.45)
        let custom=try await js("const t=document.querySelectorAll('table');return t.length===2 && t[1].rows.length===12 && t[1].rows[0].cells.length===9")
        check(custom,"直接输入 12 行 9 列并按回车，支持超出选格范围")
        if app.modal != nil {app.modal=nil;await settle()}
        if doc.text != original {await undo()}
        app.setMode(.split);await settle(0.6)
        guard let editor=doc.editor else {throw FileFailure("没有分屏编辑器")}
        let at=(original as NSString).range(of:"周雨").location
        editor.select(.init(location:at,length:0));await settle(0.1)
        app.tableAction("col-next");await settle()
        check(doc.text.contains("| 模块 | 本周进展 | 负责人 | 完成度 |") && doc.text.contains("| :--- | --- | :---: | ---: |"),"分屏移动列时对齐跟随")
        await undo()
        app.setMode(.edit);await settle(0.5)
        doc.editor?.select(.init(location:at,length:0));await settle(0.1)
        app.tableAction("align-right");await settle()
        check(doc.text==original.replacingOccurrences(of:":---:",with:"---:"),"源码模式只改目标列的对齐标记")
        check(app.save(doc),"保存修改后的文稿")
        let saved=try String(contentsOf:url,encoding:.utf8)
        check(saved==doc.text.replacingOccurrences(of:"\n",with:"\r\n"),"保存保留 CRLF 换行、其他段落和所有行内格式")
        await undo()
    }
}
#endif
