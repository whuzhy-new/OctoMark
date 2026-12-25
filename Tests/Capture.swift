import SwiftUI
import WebKit

#if OCTOMARK_QA
// The test window stays behind all user windows. Only this subclass changes the
// visibility signal sent to its embedded views. It never changes keyboard focus.
@MainActor final class VisibilityProbe:NSWindow {
    var reported:Bool? {
        didSet { NotificationCenter.default.post(name:NSWindow.didChangeOcclusionStateNotification,object:self) }
    }
    override var occlusionState: NSWindow.OcclusionState {
        if let reported {return reported ? [.visible]:[]}
        return super.occlusionState
    }
    var actualVisible:Bool {super.occlusionState.contains(.visible)}
}

@MainActor enum Capture {
    static let settingsPage = Notification.Name("OctoMark.QA.settingsPage")
    static func wait(_ time:Double = 0.5) async { try? await Task.sleep(for:.seconds(time)) }
    static func writeImage(_ img:NSImage,at url:URL) {
        if let data = img.tiffRepresentation,let rep = NSBitmapImageRep(data:data) {
            try? rep.representation(using:.png,properties:[:])?.write(to:url)
        }
    }
    @discardableResult
    static func window(_ win:NSWindow,name:String,root:URL,app:Workspace) async -> Bool {
        let out = root.appendingPathComponent(name+".png")
        print("CAPTURE",win.windowNumber,name,win.frame)
        guard let view = win.contentView?.superview, win.windowNumber>0 else {return false}
        let process = Process()
        process.executableURL = URL(fileURLWithPath:"/usr/sbin/screencapture")
        process.arguments = ["-x","-o","-l\(win.windowNumber)",out.path]
        do { try process.run();process.waitUntilExit() } catch { print(error) }
        if FileManager.default.fileExists(atPath:out.path){return true}
        print("Fallback to local view snapshot")
        if let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds){
            view.cacheDisplay(in:view.bounds,to:rep)
            let base = NSImage(size:view.bounds.size)
            base.addRepresentation(rep)
            var wk:NSImage?
            var rect:NSRect = .zero
            if let web=app.active?.reader?.web,web.window===win {
                wk = try? await web.takeSnapshot(configuration:nil)
                rect = web.convert(web.bounds,to:nil)
            }
            let image = NSImage(size:view.bounds.size)
            image.lockFocus()
            base.draw(in:view.bounds)
            wk?.draw(in:rect)
            image.unlockFocus()
            writeImage(image,at:out)
            return true
        }
        return false
    }
    // Send key events only to this isolated sheet, never to another application.
    static func checkStyleFocus(_ sheet:NSWindow,root:URL,app:Workspace) async throws {
        func key(_ code:UInt16,_ text:String,_ flags:NSEvent.ModifierFlags = []) async throws {
            for kind in [NSEvent.EventType.keyDown, .keyUp] {
                guard let event = NSEvent.keyEvent(with:kind,location:.zero,modifierFlags:flags,
                    timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:sheet.windowNumber,
                    context:nil,characters:text,charactersIgnoringModifiers:text,isARepeat:false,keyCode:code)
                    else {throw FileFailure("无法创建键盘事件")}
                sheet.sendEvent(event)
            }
            await wait(0.3)
        }
        let original = app.prefs.renderStyle.id
        try await key(124,"\u{F703}",[.function,.numericPad])
        guard app.prefs.renderStyle.id == original else {throw FileFailure("方向键提前应用了风格")}
        await window(sheet,name:"focus-right",root:root,app:app)
        try await key(36,"\r")
        guard app.prefs.renderStyle.id == "openai" else {throw FileFailure("方向键后无法用回车确认风格")}
        await window(sheet,name:"focus-selected",root:root,app:app)
        try await key(123,"\u{F702}",[.function,.numericPad])
        try await key(49," ")
        guard app.prefs.renderStyle.id == original else {throw FileFailure("空格无法确认风格")}
        app.prefs.paper = .dark
        await wait()
        await window(sheet,name:"focus-dark",root:root,app:app)
        app.prefs.paper = .light
        await wait()
        try await key(53,"\u{1B}")
        await wait(0.25)
        guard app.modal == .preferences else {throw FileFailure("返回时误关设置")}
        await window(sheet,name:"focus-back",root:root,app:app)
        print("STYLE KEYBOARD PASS")
    }
    static func tour(_ app:Workspace) async throws {
        let root = app.library.root.appendingPathComponent("Screens")
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        await wait(1.5)
        guard let win = NSApp.windows.first(where:{$0.canBecomeMain && $0.isVisible}),
            let doc = app.active, let bridge = doc.reader else { throw FileFailure("没有窗口") }
        let width = min(1360,NSScreen.main?.visibleFrame.width ?? 1360)
        let height = min(865,NSScreen.main?.visibleFrame.height ?? 865)
        func resize(_ w:CGFloat,_ h:CGFloat) async {
            win.setFrame(NSRect(origin:win.frame.origin,size:.init(width:w,height:h)),display:true)
            win.center()
            await wait(0.52)
        }
        func shot(_ key:String,_ delay:Double=0.52) async {
            await wait(delay)
            if let d = app.active {
                print(key, d.displayName, d.mode.rawValue, "line",d.visibleLine,"pos",d.position,"scroll",d.editor?.scrollView?.contentView.bounds ?? .zero, "frame", d.reader?.web?.frame ?? .zero, "failed",d.renderFailed)
                if let t = d.editor?.scrollView?.documentView as? NSTextView, let s = t.enclosingScrollView {
                    print("TEXT", t.frame,t.bounds,t.textContainerOrigin,t.visibleRect,s.frame,s.documentVisibleRect,s.contentInsets,s.contentView.bounds,s.contentView.isFlipped,t.convert(t.bounds,to:nil))
                    if let l = t.layoutManager, let c = t.textContainer {print("box",l.usedRect(for:c), "first",l.boundingRect(forGlyphRange:NSRange(location:0,length:min(1,l.numberOfGlyphs)),in:c))}
                }
                if let web = d.reader?.web {
                    if let bridge = d.reader {
                        do { try await bridge.waitForLayout() }
                        catch { print("LAYOUT FAIL",key,error) }
                    }
                    let metrics = try? await web.evaluateJavaScript("JSON.stringify({n:document.body.innerText.length, scroll:scrollY, h:innerHeight, ready:document.readyState, loaded:document.images[0]?.naturalWidth, art:document.querySelector('article')?.offsetHeight})",in:nil,contentWorld:.page)
                    let rect = web.convert(web.bounds,to:nil)
                    print("STATUS",metrics ?? "nil","occluded",!win.occlusionState.contains(.visible),"hidden",web.isHiddenOrHasHiddenAncestor,"alpha",web.alphaValue,"rect",rect)
                    let folder = root.deletingLastPathComponent().appendingPathComponent("Web")
                    try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                    let config = WKSnapshotConfiguration()
                    config.afterScreenUpdates = true
                    if let image = try? await web.takeSnapshot(configuration:config) {
                        writeImage(image,at:folder.appendingPathComponent(key+".png"))
                    }
                    await wait(0.12)
                }
            }
            await window(win,name:key,root:root,app:app)
        }
        try await bridge.waitForLayout()
        await resize(width,height)
        app.prefs.paper = .light
        await shot("01-read",0.85)
        if ProcessInfo.processInfo.arguments.contains("--visibility") {
            let trial=Manuscript(url:doc.url,source:.init(text:doc.text,format:doc.format),data:doc.baseline,mode:.split,position:.init())
            let panel=VisibilityProbe(contentRect:NSRect(x:0,y:0,width:614,height:470),styleMask:[.borderless],backing:.buffered,defer:false)
            panel.isReleasedWhenClosed=false
            panel.ignoresMouseEvents=true
            panel.reported=false
            panel.contentView = NSHostingView(rootView:DocumentPanes(app:app,doc:trial))
            panel.center()
            panel.order(.below,relativeTo:0)
            let webFolder=root.deletingLastPathComponent().appendingPathComponent("Web")
            func measure(_ key:String,_ visible:Bool) async throws {
                panel.reported=visible
                await wait(0.82)
                guard let output=trial.reader,let web=output.web else {throw FileFailure("没有排版面板")}
                try await output.waitForLayout()
                await wait(0.6)
                let rect=web.convert(web.bounds,to:nil)
                let shot=try await web.takeSnapshot(configuration:nil)
                writeImage(shot,at:webFolder.appendingPathComponent(key+".png"))
                print("STATUS simulated",visible,"actualVisible",panel.actualVisible,"occluded",!visible,"rect",rect)
                await window(panel,name:key,root:root,app:app)
            }
            try await measure("test-narrow-covered",false)
            try await measure("test-narrow-visible",true)
            panel.setContentSize(NSSize(width:484,height:404))
            try await measure("test-minimum-visible",true)
            app.prefs.paper = .warm
            trial.mode = .read
            panel.setContentSize(NSSize(width:870,height:610))
            try await measure("test-warm-covered",false)
            try await measure("test-warm-visible",true)
            app.prefs.paper = .dark
            try await measure("test-night-visible",true)
            panel.orderOut(nil)
            print("VISIBILITY PASS")
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--styles") {
            app.prefs.renderStyleID = "openai"
            await shot("openai",0.6)
            let panel = VisibilityProbe(contentRect:NSRect(x:0,y:0,width:318,height:388),styleMask:[.borderless],backing:.buffered,defer:false)
            panel.isReleasedWhenClosed = false
            panel.ignoresMouseEvents = true
            panel.contentView = NSHostingView(rootView:AppearanceEditor(app:app).padding(20).frame(width:318))
            panel.center()
            panel.order(.below,relativeTo:0)
            await wait()
            await window(panel,name:"style-controls",root:root,app:app)
            NotificationCenter.default.post(name:Notification.Name("OctoMark.QA.styles"),object:nil)
            await wait()
            await window(panel,name:"style-grid",root:root,app:app)
            app.prefs.paper = .dark
            app.prefs.renderStyleID = "terminal"
            panel.contentView = NSHostingView(rootView:AppearanceEditor(app:app).padding(20).frame(width:318).environment(\.colorScheme,.dark))
            panel.appearance = NSAppearance(named:.darkAqua)
            await wait()
            NotificationCenter.default.post(name:Notification.Name("OctoMark.QA.styles"),object:nil)
            await wait()
            await window(panel,name:"style-last",root:root,app:app)
            panel.orderOut(nil)
            print("STYLES PASS")
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--settings") {
            app.modal = .preferences
            await wait(0.82)
            guard let sheet = win.attachedSheet else {throw FileFailure("没有设置窗口")}
            for n in 0..<4 {
                NotificationCenter.default.post(name:settingsPage,object:n)
                await wait(0.46)
                await window(sheet,name:"settings-\(n)",root:root,app:app)
                if n == 2 {
                    NotificationCenter.default.post(name:Notification.Name("OctoMark.QA.styles"),object:nil)
                    await wait()
                    await window(sheet,name:"style-gallery",root:root,app:app)
                    if ProcessInfo.processInfo.arguments.contains("--keyboard") {
                        try await checkStyleFocus(sheet,root:root,app:app)
                    }
                }
            }
            app.modal = nil
            await wait()
            if ProcessInfo.processInfo.arguments.contains("--keyboard") {
                app.beginFind(replace:true)
                await wait()
                await window(win,name:"field-find",root:root,app:app)
                app.endFind()
                app.modal = .link
                await wait()
                guard let link = win.attachedSheet else {throw FileFailure("没有链接窗口")}
                await window(link,name:"field-link",root:root,app:app)
                app.modal = nil
                await wait()
            }
            print("SETTINGS PASS")
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--first") {return}
        if ProcessInfo.processInfo.arguments.contains("--tabs") {
            let dir = doc.url.deletingLastPathComponent()
            let folder = dir.deletingLastPathComponent().appendingPathComponent("示例文稿")
            for url in [dir.appendingPathComponent("Markdown 速查.md"),dir.appendingPathComponent("公式与图表.md"),folder.appendingPathComponent("旅行清单.md"),folder.appendingPathComponent("读书笔记.md"),folder.appendingPathComponent("潮汐之间.md")] {
                app.open(url,mode:.read)
                await wait(0.35)
            }
            app.activate(app.docs[1])
            await shot("20-tabs",0.85)
            if ProcessInfo.processInfo.arguments.contains("--header") {
                app.prefs.paper = .dark
                await shot("20-dark",0.65)
                app.prefs.paper = .warm
                await shot("20-warm",0.65)
                app.prefs.paper = .light
                print("HEADER PASS")
                return
            }
            let ids=app.docs.map(\.id)
            if let team=app.createGroup(for:ids[0],name:"入门指南",tint:0),
               let notes=app.createGroup(for:ids[3],name:"笔记",tint:2) {
                app.placeTab(ids[1],relativeTo:team,at:.inside)
                app.placeTab(ids[2],relativeTo:team,at:.inside)
                app.placeTab(ids[4],relativeTo:notes,at:.inside)
                await shot("20-groups",0.65)
                app.toggleGroup(notes)
                await shot("20-folded",0.65)
                app.prefs.paper = .dark
                await resize(900,650)
                await shot("20-group-narrow",0.75)
                app.prefs.paper = .light
                app.dissolveGroup(team)
                app.dissolveGroup(notes)
                await resize(width,height)
            }
            app.activate(doc)
            await shot("21-first",0.85)
            app.setMode(.edit)
            await shot("22-edit",0.75)
            app.setMode(.split)
            await shot("23-split",0.95)
            app.setMode(.read)
            await shot("24-read",0.8)
            app.prefs.paper = .dark
            await shot("25-dark")
            app.prefs.paper = .light
            app.showRecent = true
            await shot("26-recent")
            app.showRecent = false
            app.toggleCollapsed(dir.path)
            await shot("27-fold")
            app.activate(app.docs[5])
            await resize(895,635)
            await shot("28-narrow",0.85)
            app.modal = .preferences
            await shot("29-preferences",0.8)
            app.modal = nil
            await wait(0.4)
            await resize(width,height)
            print("TABS PASS")
            return
        }
        app.setMode(.edit)
        await shot("02-edit")
        app.setMode(.split)
        await shot("03-split")
        app.outline = false
        await shot("04-split-wide")
        app.beginFind(replace:true)
        doc.query = "文稿"
        await shot("05-find")
        app.endFind()
        app.prefs.paper = .dark
        app.setMode(.read)
        await shot("06-dark",0.85)
        app.prefs.paper = .warm
        app.focus = true
        await shot("07-warm",0.85)
        app.focus = false
        app.prefs.paper = .light
        app.outline = true
        let dir = doc.url.deletingLastPathComponent()
        if let math = app.open(dir.appendingPathComponent("公式与图表.md"),mode:.read) {
            await shot("08-diagrams",1)
            math.jump(line:18)
            await shot("09-sequence")
        }
        if app.open(dir.appendingPathComponent("Markdown 速查.md"),mode:.read) != nil {
            await shot("10-guide",0.8)
        }
        app.activate(doc)
        for (modal,key) in [(Modal.search,"11-search"),(.commands,"12-command"),(.preferences,"13-settings"),(.statistics,"14-statistics")] {
            app.modal = modal
            await shot(key)
            if let sheet = win.attachedSheet { await window(sheet,name:key+"-sheet",root:root,app:app) }
            app.modal = nil
            await wait(0.42)
        }
        await resize(870,610)
        await shot("15-narrow")
        app.outline = false
        app.setMode(.split)
        await shot("16-narrow-split")
        await resize(740,510)
        await shot("17-minimum")
        await resize(width,height)
        app.newDocument(name:"空白文稿")
        await shot("18-blank")
        print("TOUR PASS")
    }
}
#endif
