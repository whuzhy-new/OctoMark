import SwiftUI
import WebKit
import UniformTypeIdentifiers

/// WebKit presents the article and reports source edits. The manuscript owns
/// the text, undo history and all file operations.
struct Reader: NSViewRepresentable {
    @ObservedObject var doc: Manuscript
    @ObservedObject var app: Workspace
    @Environment(\.colorScheme) var scheme
    func makeCoordinator() -> ReaderBridge { ReaderBridge(doc:doc,app:app) }
    func makeNSView(context: Context) -> WKWebView {
        let view = context.coordinator.create()
        doc.reader = context.coordinator
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.schedule(scheme:scheme,preferences:app.prefs,compact:doc.mode == .split)
    }
    static func dismantleNSView(_ view: WKWebView, coordinator: ReaderBridge) {
        coordinator.stop()
    }
}

// AppKit can send the Edit menu's Select All action without a DOM keydown.
@MainActor private final class ReadingWebView: WKWebView {
    weak var bridge: ReaderBridge?
    override func selectAll(_ sender:Any?) {
        guard bridge?.selectReadingContent() == true else {super.selectAll(sender);return}
    }
}

@MainActor final class ReaderBridge: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    let doc: Manuscript
    unowned let app: Workspace
    private(set) var web: WKWebView?
    private var ready = false
    private var timeout:DispatchWorkItem?
    private var indicator:DispatchWorkItem?
    private(set) var hasPresented = false
    #if OCTOMARK_QA
    var layoutTimeout:TimeInterval = 12
    var testRenderVersion:Int { revision }
    #else
    private let layoutTimeout:TimeInterval = 12
    #endif
    private var lastRevision = -1
    private var lastURL: URL?
    private var revision = 0
    private var editSequence = 0
    private var renderedDocRevision = -1
    private var work: DispatchWorkItem?
    private var prefs = Preferences()
    private var compact = false
    private var enteringReader = true
    private var scheme = ColorScheme.light
    private var didRequest = false
    private var awaitingImages = false
    private var finished = -1
    private var options: [String:Any] {
        [
            "colors":prefs.colors(scheme), "typeface":prefs.readingTypeface?.rawValue ?? "preset",
            "style":prefs.renderStyle.id,
            "size":prefs.fontSize, "measure":prefs.measure,"leading":prefs.leading,
            "editable":doc.mode == .read && doc.reader === self && !compact,
            "compact":compact, "dark":prefs.resolved(scheme) == .dark,
            "remote":prefs.allowRemoteImages, "breaks":prefs.softBreaks
        ]
    }

    init(doc: Manuscript, app: Workspace) { self.doc = doc; self.app = app }

    func create() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.userContentController.add(self,name:"documentEvent")
        let view = ReadingWebView(frame:.zero,configuration:config)
        view.focusRingType = .none
        view.bridge = self
        view.allowsMagnification = false
        view.allowsBackForwardNavigationGestures = false
        view.navigationDelegate = self
        web = view
        NotificationCenter.default.addObserver(self,selector:#selector(visibilityChanged(_:)),name:NSWindow.didChangeOcclusionStateNotification,object:nil)
        watchLayout()
        if let path = Bundle.main.resourceURL?.appendingPathComponent("Reader") {
            view.loadFileURL(path.appendingPathComponent("index.html"),allowingReadAccessTo:path)
        }
        return view
    }

    @objc private func visibilityChanged(_ notification:Notification) {
        guard let window = notification.object as? NSWindow,window === web?.window,
              window.occlusionState.contains(.visible),ready,let web else {return}
        // AppKit can discard backing surfaces of a fully covered window.
        // Ask for a fresh display without reloading the article or moving the caret.
        web.needsDisplay = true
        invoke("window.dispatchEvent(new Event('resize'))")
    }
    private func endWatch() {
        indicator?.cancel()
        timeout?.cancel()
        indicator=nil
        timeout=nil
    }
    private func watchLayout() {
        endWatch()
        let stamp = revision
        let pulse = DispatchWorkItem { [weak self] in
            guard let self,self.web != nil,self.revision==stamp,self.finished != stamp else {return}
            self.doc.loading = true
        }
        let expiry = DispatchWorkItem { [weak self] in
            guard let self,self.web != nil,self.revision==stamp,self.finished != stamp else {return}
            self.failLayout()
        }
        indicator=pulse
        timeout=expiry
        DispatchQueue.main.asyncAfter(deadline:.now()+0.55,execute:pulse)
        DispatchQueue.main.asyncAfter(deadline:.now()+layoutTimeout,execute:expiry)
    }
    private func failLayout() {
        guard web != nil else {return}
        endWatch()
        doc.loading=false
        doc.renderFailed=true
    }
    func stop() {
        NotificationCenter.default.removeObserver(self)
        endWatch()
        work?.cancel()
        revision += 1
        web?.configuration.userContentController.removeScriptMessageHandler(forName:"documentEvent")
        web?.navigationDelegate = nil
        web?.stopLoading()
        web = nil
        ready = false
        if doc.reader === self {
            doc.reader = nil
            DispatchQueue.main.async { [weak doc] in
                guard let doc,doc.reader==nil else {return}
                doc.readingStyles = nil
                if doc.loading {doc.loading=false}
                if doc.renderFailed {doc.renderFailed=false}
            }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let root = Bundle.main.resourceURL?.appendingPathComponent("Reader/index.html")
        let ok = action.request.url?.standardizedFileURL.path == root?.standardizedFileURL.path && action.navigationType == .other
        decisionHandler(ok ? .allow : .cancel)
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        ready = false
        failLayout()
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !ready else {return}
        invoke("return typeof window.paperAPI?.load === 'function'") { [weak self] result in
            guard let self,self.web != nil,!self.ready else {return}
            if case .success(let available) = result,available as? Bool == true {
                self.ready = true
                self.render()
            } else {self.failLayout()}
        }
    }
    func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error) {
        if (error as NSError).code != NSURLErrorCancelled {failLayout()}
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled {failLayout()}
    }
    func retry() {
        work?.cancel()
        revision += 1
        ready = false
        hasPresented = false
        awaitingImages = false
        watchLayout()
        doc.renderFailed = false
        if let root = Bundle.main.resourceURL?.appendingPathComponent("Reader") {
            web?.loadFileURL(root.appendingPathComponent("index.html"),allowingReadAccessTo:root)
        }
    }
    func schedule(scheme: ColorScheme, preferences: Preferences, compact: Bool) {
        // Changes to unrelated controls must not invalidate layout or reset an independent scroll.
        let redraw = preferences.paper != prefs.paper || preferences.readingTypeface != prefs.readingTypeface ||
            preferences.fontSize != prefs.fontSize || preferences.measure != prefs.measure ||
            preferences.leading != prefs.leading || preferences.allowRemoteImages != prefs.allowRemoteImages ||
            preferences.softBreaks != prefs.softBreaks
        let styleChanged = preferences.renderStyleID != prefs.renderStyleID
        self.prefs = preferences
        guard !didRequest || lastRevision != doc.revision || scheme != self.scheme || redraw ||
                compact != self.compact || lastURL != doc.url else {
            // Restyle the existing document so a search, selection or IME session survives.
            if ready && styleChanged {
                invoke("window.paperAPI.setStyle(id)", ["id":preferences.renderStyle.id])
            }
            return
        }
        let changedText = didRequest && lastRevision != doc.revision
        if self.compact && !compact { enteringReader = true }
        self.compact = compact
        self.scheme = scheme
        web?.underPageBackgroundColor = Brand.rgb(preferences.colors(scheme)["bg"]!)
        didRequest = true
        lastRevision = doc.revision
        lastURL = doc.url
        work?.cancel()
        guard ready else { return }
        let operation = DispatchWorkItem { [weak self] in self?.render() }
        work = operation
        DispatchQueue.main.asyncAfter(deadline:.now()+(changedText ? 0.105 : 0.01),execute:operation)
    }
    func invoke(_ code: String, _ args: [String:Any] = [:], completion: (@MainActor @Sendable (Result<Any,Error>)->Void)? = nil) {
        web?.callAsyncJavaScript(code,arguments:args,in:nil,in:.page,completionHandler:completion)
    }
    fileprivate func selectReadingContent() -> Bool {
        guard ready, app.active === doc, doc.reader === self, doc.mode == .read, !compact else {return false}
        invoke("window.paperAPI.selectAll()")
        return true
    }
    // Focusing the DOM alone is insufficient on macOS. After a tab or view
    // switch the old NSTextView or the window can still own keyboard input.
    private var canFocusPaper: Bool {
        guard app.active === doc, doc.reader === self, doc.mode == .read, !compact,
              !doc.findShown, app.modal == nil, let window = web?.window,
              window.attachedSheet == nil else { return false }
        return (window.firstResponder as? NSTextView)?.isFieldEditor != true
    }
    func focusPaper() {
        guard canFocusPaper, let web, let window = web.window else { return }
        if let view = window.firstResponder as? NSView,
           view === web || view.isDescendant(of:web) { return }
        window.makeFirstResponder(web)
    }
    func reflectBuffer() {
        guard ready, doc.mode == .read, doc.reader === self, app.active === doc else {return}
        work?.cancel()
        render()
    }
    private func render() {
        guard ready else { return }
        revision += 1
        let token = revision
        editSequence = 0
        lastRevision = doc.revision
        renderedDocRevision = doc.revision
        let writing = doc.reader === self && doc.readingStyles != nil && doc.mode == .read
        let caret: Any = writing ? doc.selection.location as Any : NSNull()
        var settings = options
        let openingBlank = enteringReader && canFocusPaper && doc.text.utf8.allSatisfy { $0 == 32 || $0 == 9 || $0 == 10 }
        enteringReader = false
        settings["focusEmpty"] = openingBlank
        if openingBlank { focusPaper() }
        if doc.reader === self { doc.readingStyles = nil; doc.readingGap = "" }
        awaitingImages = false
        doc.renderFailed = false
        watchLayout()
        invoke("window.paperAPI.load(value, settings, pos, rev, caret, length)",["caret":caret,"length":doc.selection.length,"value":doc.text,"settings":settings,"pos":doc.position.json,"rev":revision]) { [weak self] status in
            guard let self, self.revision == token else { return }
            if case .failure(let error) = status {
                self.failLayout()
                NSLog("Typesetting failed: %@",error.localizedDescription)
            } else if openingBlank { self.focusPaper() }
        }
    }
    func scroll(to pos: ReadingPosition) {
        guard ready else { return }
        invoke("window.paperAPI.move(pos)",["pos":pos.json])
    }
    func anchor(_ id: String) {
        guard ready else { return }
        invoke("return window.paperAPI.focusAnchor(id)",["id":id]) { [weak self] result in
            guard let self else { return }
            self.doc.bookmark = nil
            if case .success(let ok) = result, (ok as? Bool) != true { self.app.notify("未找到对应的标题") }
        }
    }
    func find(_ delta: Int) {
        let key = doc.query
        guard ready else { return }
        invoke("return window.paperAPI.search(q, exact, delta)",["q":key,"exact":doc.matchCase,"delta":delta]) { [weak self] result in
            if case .success(let value) = result, self?.doc.query == key,self?.doc.mode == .read,self?.doc.findShown == true { self?.doc.resultText = value as? String ?? "" }
        }
    }
    func clearFind() {
        if ready { invoke("window.paperAPI.clearSearch()") }
        guard doc.mode == .read, app.active === doc, doc.reader === self else {return}
        DispatchQueue.main.async { [weak self] in
            guard let self, let web = self.web, let window = web.window,
                  !self.doc.findShown, self.doc.mode == .read, self.app.active === self.doc,
                  self.doc.reader === self, self.app.modal == nil, window.attachedSheet == nil else {return}
            window.makeFirstResponder(web)
            self.invoke("return window.paperAPI.resume(caret, length)",
                        ["caret":self.doc.selection.location,"length":self.doc.selection.length])
        }
    }
    func replace(all:Bool) {
        guard ready, doc.findShown, !doc.query.isEmpty, doc.mode == .read, doc.reader === self,
              app.active === doc, doc.revision == renderedDocRevision else {return}
        let query = doc.query, token = revision
        invoke("return window.paperAPI.replaceFound(q, exact, text, all)",
               ["q":query,"exact":doc.matchCase,"text":doc.replacement,"all":all]) { [weak self] result in
            guard let self, self.doc.query == query, self.revision == token, self.app.active === self.doc else {return}
            guard case .success(let value) = result, let info = value as? [String:Any],
                  let count = info["count"] as? Int, let skipped = info["skipped"] as? Int else {
                self.app.notify("未能完成替换，请检查文稿")
                return
            }
            self.doc.resultText = info["status"] as? String ?? ""
            if info["capped"] as? Bool == true {
                self.app.notify("本次处理了前 5000 处匹配，已替换 \(count) 处")
            } else if skipped > 0 {
                self.app.notify("已替换 \(count) 处，跳过 \(skipped) 处无法保留格式的内容")
            } else if all {self.app.notify("已替换 \(count) 处")}
        }
    }
    // The web view applies the same splice optimistically. Accept each edit
    // exactly once, and never re-render its echo under an active input method.
    private func acceptEdit(_ data:[String:Any]) -> Bool {
        let text = doc.text as NSString
        guard renderedDocRevision == doc.revision, let seq = data["sequence"] as? Int,
              seq == editSequence + 1, let start = data["location"] as? Int,
              let old = data["old"] as? String, let value = data["value"] as? String,
              !value.utf8.contains(0), !value.utf8.contains(13),
              let caret = data["caret"] as? Int, let prior = data["previous"] as? Int,
              start >= 0, start <= text.length, old.utf16.count <= text.length-start else {return false}
        let range = NSRange(location:start,length:old.utf16.count)
        func valid(_ n:Int, in s:NSString) -> Bool {
            n >= 0 && n <= s.length && (n == s.length || !(0xDC00...0xDFFF).contains(s.character(at:n)))
        }
        guard valid(start,in:text),valid(NSMaxRange(range),in:text),valid(prior,in:text),
              text.substring(with:range).utf16.elementsEqual(old.utf16) else {return false}
        let edit = TextEdit(range:range,value:value,selection:NSRange(location:caret,length:0))
        let result = edit.applying(doc.text)
        guard valid(caret,in:result as NSString) else {return false}
        let previous = NSRange(location:prior,length:0)
        // Typing a trigger and applying its style have separate undo stops.
        // Only publish the final buffer. Neither autosave nor the active IME
        // should ever see the intermediate, literal version during conversion.
        if let literal = data["literal"] as? [String:Any],
           let base = literal["location"] as? Int, let count = literal["length"] as? Int,
           let raw = literal["value"] as? String, let at = literal["caret"] as? Int,
           base >= 0, base <= start, count >= NSMaxRange(range)-base, count <= text.length-base,
           valid(base,in:text), valid(base+count,in:text), !raw.utf8.contains(0), !raw.utf8.contains(13),
           at >= base, valid(at-base,in:raw as NSString) {
            let typed = TextEdit(range:NSRange(location:base,length:count),value:raw,
                                 selection:NSRange(location:at,length:0))
            let finalRange = NSRange(location:base,length:count-range.length+value.utf16.count)
            let converted = TextEdit(range:NSRange(location:base,length:raw.utf16.count),
                                     value:(result as NSString).substring(with:finalRange),selection:edit.selection)
            app.recordLiteralInput(doc,edit:typed,prior:previous)
            app.recordEdit(doc,edit:converted,prior:typed.selection,typing:false,original:typed.applying(doc.text))
        } else {
            app.recordEdit(doc,edit:edit,prior:previous,typing:data["typing"] as? Bool == true)
        }
        doc.selection = edit.selection
        app.textChanged(doc,result)
        editSequence = seq
        lastRevision = doc.revision
        renderedDocRevision = doc.revision
        return true
    }

    func userContentController(_ userContentController: WKUserContentController,didReceive message: WKScriptMessage) {
        guard web != nil, message.frameInfo.isMainFrame, let data = message.body as? [String:Any], let type = data["type"] as? String else { return }
        if ["copy","link","task","image","edit","position","positioned"].contains(type),
           (app.active !== doc || doc.reader !== self) {return}
        let token = data["version"] as? Int
        if let token, token != revision { return }
        if ["writing","readToolbar","readEdit","readFinish","readHistory","readUnsupported","readInsert"].contains(type) {
            guard token == revision, app.active === doc, doc.reader === self,
                  doc.mode == .read, !compact else {return}
            switch type {
            case "writing":
                let styles = (data["styles"] as? [String]).map {Set($0)}
                if styles != doc.readingStyles {doc.readingStyles = styles}
                if let caret = data["caret"] as? Int, let length = data["length"] as? Int,
                   caret >= 0, length >= 0, caret <= doc.text.utf16.count,
                   length <= doc.text.utf16.count-caret, renderedDocRevision == doc.revision {
                    doc.selection = NSRange(location:caret,length:length)
                    doc.readingGap = (data["gap"] as? String) ?? ""
                }
            case "readToolbar":
                var anchor: CGRect?
                if let box = data["rect"] as? [String:Double], let x = box["x"], let y = box["y"],
                   let w = box["width"], let h = box["height"], w >= 0, h > 0,
                   doc.readingStyles != nil, doc.selection.length > 0, renderedDocRevision == doc.revision {
                    anchor = CGRect(x:x,y:y,width:w,height:h)
                }
                if anchor != doc.readingAnchor { doc.readingAnchor = anchor }
            case "readUnsupported":
                app.notify("此处的格式无法保留，已取消本次修改。可按 ⌘1 编辑源码")
            case "readInsert":
                guard doc.revision == renderedDocRevision, doc.readingStyles != nil,
                      app.modal == nil, !doc.findShown else {return}
                switch data["value"] as? String {
                case "image": app.pickImage(doc)
                case "link":
                    app.newLinkText = ""
                    app.modal = .link
                case "pasteImage": app.pasteImage(to:doc)
                default: break
                }
            case "readEdit":
                if !acceptEdit(data) {
                    work?.cancel()
                    render()
                    app.notify("文稿已更改，请检查刚才的输入")
                }
            case "readFinish":
                guard data["sequence"] as? Int == editSequence, doc.readingStyles == nil,
                      doc.revision == renderedDocRevision else {return}
                work?.cancel()
                render()
            case "readHistory": app.performHistory(redo:data["redo"] as? Bool == true)
            default: break
            }
            return
        }
        let value = data["value"] as? String ?? ""
        let line = data["line"] as? Int ?? 0
        switch type {
        case "initialized":
            guard !ready else {return}
            ready = true
            render()
        case "ready":
            endWatch()
            hasPresented = true
            if doc.renderFailed { doc.renderFailed = false }
            finished = revision
            doc.loading = false
            if let id = doc.bookmark { anchor(id) }
            if doc.findShown && !doc.query.isEmpty && doc.mode == .read { find(0) }
        case "images":
            if let paths = data["paths"] as? [String] { images(paths,version:revision) }
        case "imagesReady": awaitingImages = false
        case "positioned":
            // A jump must refresh the visible percentage without scrolling the other pane again.
            if doc.mode == .read, let metric = data["progress"] as? Double {
                let value = max(0,min(1,metric))
                if abs(doc.progress-value)>0.0001 {doc.progress = value}
            }
        case "position":
            guard finished == revision else { return }
            doc.track(side:.read,line:line,fraction:data["fraction"] as? Double ?? 0,progress:data["progress"] as? Double ?? 0,sync:prefs.syncScroll)
        case "copy": app.copy(value,message:"代码已复制")
        case "copyCells":
            guard token == revision,app.active === doc,doc.mode == .read,!compact else {return}
            app.copy(value,message:"单元格已复制")
        case "link": app.follow(value,from:doc,wiki:data["wiki"] as? Bool == true)
        case "image":
            if let base64 = value.split(separator:",",maxSplits:1).last, let bytes = Data(base64Encoded:String(base64)), let image = NSImage(data:bytes) {
                app.previewImage = image
                app.modal = .image
            }
        case "task":
            if doc.revision == renderedDocRevision { app.toggleTask(line:line,checked:data["checked"] as? Bool == true) }
            else { render() }
        case "edit":
            doc.jump(line:line,select:true)
            doc.editor?.focus()
        default: break
        }
    }

    private func images(_ paths: [String], version: Int) {
        let base = doc.url.deletingLastPathComponent()
        let scope = app.roots.map(\.url).filter { doc.url.isInside($0) }.max { $0.path.count < $1.path.count } ?? base
        awaitingImages = true
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            var map = [String:String]()
            var total = 0
            for path in paths {
                map[path] = ""
                guard total <= 64_000_000, let target = path.removingPercentEncoding, !target.hasPrefix("/") else { continue }
                let url = base.appendingPathComponent(target).normalized
                guard url.isInside(scope),let encoded = Self.dataURL(url) else { continue }
                map[path] = encoded
                total += encoded.utf8.count
            }
            let images = map
            DispatchQueue.main.async {
                guard let self, self.revision == version else { return }
                self.invoke("await window.paperAPI.fillImages(map, rev)",["map":images,"rev":version]) { [weak self] _ in
                    if self?.revision == version { self?.awaitingImages = false }
                }
            }
        }
    }
    nonisolated static func dataURL(_ url: URL) -> String? {
        let ext = url.pathExtension.lowercased()
        guard ["jpeg","jpg","png","webp","gif","svg","avif"].contains(ext), let mime = UTType(filenameExtension:ext)?.preferredMIMEType,
              let attr = try? url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey]), attr.isRegularFile == true,
              let size = attr.fileSize,size < 32_000_000,let bytes = try? Data(contentsOf:url) else { return nil }
        return "data:\(mime);base64,"+bytes.base64EncodedString()
    }

    func waitForLayout() async throws {
        for _ in 0..<160 {
            if doc.renderFailed { break }
            if ready && !awaitingImages && finished == revision && renderedDocRevision == doc.revision && revision > 0 { return }
            try await Task.sleep(nanoseconds:50_000_000)
        }
        throw FileFailure("排版尚未完成，请稍后重试。")
    }
}

extension ReadingPosition {
    var json: [String:Any] { ["line":line,"fraction":fraction,"progress":progress] }
}
