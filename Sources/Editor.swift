import SwiftUI
import UniformTypeIdentifiers

struct Editor: NSViewRepresentable {
    @ObservedObject var doc: Manuscript
    @ObservedObject var app: Workspace
    @Environment(\.colorScheme) var scheme
    func makeCoordinator() -> EditorBridge { EditorBridge(doc:doc,app:app) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = context.coordinator.create()
        doc.editor = context.coordinator
        return scroll
    }
    func updateNSView(_ view:NSScrollView,context:Context) {
        context.coordinator.update(scheme:scheme,preferences:app.prefs,compact:doc.mode == .split)
    }
    static func dismantleNSView(_ view:NSScrollView,coordinator:EditorBridge) { coordinator.stop() }
}

@MainActor
final class SourceView: NSTextView {
    weak var bridge: EditorBridge?
    // Never record NSTextView's private undo objects. Those target a discarded view.
    override var undoManager:UndoManager? { nil }
    override func insertText(_ input:Any,replacementRange:NSRange) {
        if let text = input as? String {
            super.insertText(TextSource.normalizedLines(text),replacementRange:replacementRange)
        } else if let rich = input as? NSAttributedString,rich.string.utf8.contains(13) {
            super.insertText(TextSource.normalizedLines(rich.string),replacementRange:replacementRange)
        } else {super.insertText(input,replacementRange:replacementRange)}
    }

    override func paste(_ sender:Any?) {
        guard let board = bridge?.app.pasteboard else {return}
        if let raw = board.string(forType:.string) { insertText(raw,replacementRange:selectedRange()); return }
        if let data = board.data(forType:.png) {
            bridge?.attach(data)
        } else if let data = board.data(forType:.tiff), let rep = NSBitmapImageRep(data:data), let png = rep.representation(using:.png,properties:[:]) {
            bridge?.attach(png)
        } else {
            #if !OCTOMARK_QA
            super.paste(sender)
            #endif
        }
    }
    override func performDragOperation(_ sender:NSDraggingInfo) -> Bool {
        if let urls = sender.draggingPasteboard.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL], !urls.isEmpty {
            let point = convert(sender.draggingLocation,from:nil)
            setSelectedRange(.init(location:characterIndexForInsertion(at:point),length:0))
            bridge?.drop(urls)
            return true
        }
        return super.performDragOperation(sender)
    }
    override func draw(_ dirtyRect:NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !hasMarkedText() {
            let f = font ?? .systemFont(ofSize:17)
            ("写点什么…" as NSString).draw(at:textContainerOrigin,withAttributes:[.foregroundColor:NSColor.placeholderTextColor,.font:f])
        }
    }
}

@MainActor
final class EditorBridge: NSObject,NSTextViewDelegate {
    let doc: Manuscript
    unowned let app: Workspace
    var view: SourceView!
    weak var scrollView: NSScrollView?
    var prefs = Preferences()
    var compact = false
    var scheme: ColorScheme = .light
    private var pendingEdit:(edit:TextEdit,selection:NSRange)?
    private var commandEdit:TextEdit?
    private var changed = false
    private var relayout:DispatchWorkItem?
    private var repositioning = false
    private var styling = false
    private var loading = true
    private var styleWork: DispatchWorkItem?
    private var pendingScroll: DispatchWorkItem?
    private var lastAutoScroll = Date.distantPast
    private var lastVisible = -1
    private var lastEditLine = -1
    private var matches:[NSRange] = []
    private var searchIndex = -1
    init(doc: Manuscript, app: Workspace) { self.doc = doc; self.app = app }

    func create() -> NSScrollView {
        let scroller = NSScrollView(frame:NSRect(x:0,y:0,width:700,height:500))
        scroller.hasVerticalScroller = true
        scroller.autohidesScrollers = true
        scroller.borderType = .noBorder
        scroller.focusRingType = .none
        scroller.drawsBackground = false
        scroller.contentView.postsBoundsChangedNotifications = true
        scroller.contentView.postsFrameChangedNotifications = true
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let box = NSTextContainer(size:.init(width:700,height:CGFloat.greatestFiniteMagnitude))
        box.widthTracksTextView = true
        box.lineFragmentPadding = 0
        layout.addTextContainer(box)
        let editor = SourceView(frame:scroller.bounds,textContainer:box)
        editor.focusRingType = .none
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.maxSize = .init(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        editor.minSize = .init(width:0,height:scroller.contentSize.height)
        editor.isRichText = false
        editor.isEditable = true
        editor.isSelectable = true
        editor.drawsBackground = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.isAutomaticDataDetectionEnabled = false
        editor.isAutomaticTextCompletionEnabled = false
        editor.usesFindBar = false
        editor.usesFontPanel = false
        editor.string = doc.text
        editor.setSelectedRange(MarkdownEdit.safe(doc.selection,in:doc.text))
        editor.allowsUndo = false
        editor.setAccessibilityLabel("Markdown 编辑区")
        editor.registerForDraggedTypes([.fileURL,.string,.png,.tiff])
        editor.delegate = self
        editor.bridge = self
        scroller.documentView = editor
        // NSTextView can acquire a negative origin before insertion in a flipped clip view.
        editor.setFrameOrigin(.zero)
        self.view = editor
        self.scrollView = scroller
        NotificationCenter.default.addObserver(self,selector:#selector(boundsChanged),name:NSView.boundsDidChangeNotification,object:scroller.contentView)
        NotificationCenter.default.addObserver(self,selector:#selector(resize),name:NSView.frameDidChangeNotification,object:scroller.contentView)
        DispatchQueue.main.async { [weak self] in
            guard let self,self.doc.editor === self else { return }
            self.resize()
            self.style()
            self.loading = false
            if !self.doc.findShown { self.focus() }
            self.scroll(to:self.doc.position)
            self.selectionUpdated()
            if self.doc.findShown {self.find(0)}
        }
        return scroller
    }

    func stop() {
        if doc.editor === self { doc.selection = view.selectedRange(); doc.lastStep = nil }
        NotificationCenter.default.removeObserver(self)
        relayout?.cancel()
        view.delegate = nil
        view.bridge = nil
        styleWork?.cancel()
        pendingScroll?.cancel()
        if doc.editor === self { doc.editor = nil }
    }
    func update(scheme:ColorScheme,preferences:Preferences,compact:Bool) {
        let reset = !changed || self.scheme != scheme || self.compact != compact ||
            prefs.paper != preferences.paper || prefs.typeface != preferences.typeface ||
            prefs.fontSize != preferences.fontSize || prefs.measure != preferences.measure ||
            prefs.leading != preferences.leading || prefs.paragraphFocus != preferences.paragraphFocus ||
            prefs.useMonoSource != preferences.useMonoSource || prefs.highlightSource != preferences.highlightSource
        changed = true
        self.scheme = scheme
        prefs = preferences
        self.compact = compact
        if !view.string.utf16.elementsEqual(doc.text.utf16) && !view.hasMarkedText() {
            styling = true
            view.string = doc.text
            view.setSelectedRange(MarkdownEdit.safe(doc.selection,in:doc.text))
            styling = false
            queueStyle()
            clearSearch()
            if doc.findShown { DispatchQueue.main.async { [weak self] in
                guard let self,self.doc.findShown,self.doc.editor === self else {return}
                self.find(0,move:false)
            }}
        }
        if reset { resize(); queueStyle() }
    }
    @objc func resize() {
        guard let scroller = scrollView,view != nil else { return }
        guard scroller.contentSize.width>0,scroller.contentSize.height>0 else {return}
        pendingScroll?.cancel()
        repositioning = true
        let width = scroller.contentSize.width
        let margin = compact ? Brand.compactMargin : max(Brand.sourceMargin,(width-CGFloat(prefs.measure))/2)
        let inset = NSSize(width:round(margin),height:compact ? 28 : 38)
        if view.textContainerInset != inset { view.textContainerInset = inset }
        view.minSize = .init(width:0,height:scroller.contentSize.height)
        if view.frame.origin != .zero {view.setFrameOrigin(.zero)}
        relayout?.cancel()
        let restore = DispatchWorkItem { [weak self] in
            guard let self else {return}
            if self.view.frame.origin != .zero { self.view.setFrameOrigin(.zero) }
            if !self.view.hasMarkedText() { self.scroll(to:self.doc.position) }
            self.repositioning = false
        }
        relayout = restore
        DispatchQueue.main.asyncAfter(deadline:.now()+0.035,execute:restore)
    }
    func queueStyle() {
        styleWork?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.style() }
        styleWork = item
        DispatchQueue.main.asyncAfter(deadline:.now()+(doc.text.utf16.count>12000 ? 0.075 : 0.012),execute:item)
    }
    func style() {
        guard !styling,!view.hasMarkedText() else { return }
        styling = true
        MarkdownStyle.update(view,prefs,scheme:scheme,compact:compact)
        if view.frame.origin != .zero {view.setFrameOrigin(.zero)}
        styling = false
    }

    func textView(_ textView:NSTextView,shouldChangeTextIn affectedCharRange:NSRange,replacementString:String?) -> Bool {
        if !textView.hasMarkedText(), let value = replacementString, affectedCharRange.location != NSNotFound,
           NSMaxRange(affectedCharRange)<=doc.text.utf16.count {
            pendingEdit = (.literal(value,range:affectedCharRange),textView.selectedRange())
        }
        return true
    }

    func reflectBuffer(_ edit:TextEdit) {
        guard !view.hasMarkedText(),!view.string.utf16.elementsEqual(doc.text.utf16) else {return}
        styling = true
        if NSMaxRange(edit.range)<=view.string.utf16.count {
            view.textStorage?.replaceCharacters(in:edit.range,with:edit.value)
        }
        if !view.string.utf16.elementsEqual(doc.text.utf16) {view.string = doc.text}
        select(doc.selection)
        styling = false
        selectionUpdated()
        queueStyle()
        view.scrollRangeToVisible(view.selectedRange())
        if doc.findShown { find(0,move:false) }
    }

    func textDidChange(_ notification:Notification) {
        guard !styling,!loading,!view.hasMarkedText() else { return }
        let value = view.string, selected = view.selectedRange()
        if !doc.text.utf16.elementsEqual(value.utf16) {
            let hint = commandEdit ?? pendingEdit?.edit
            let edit:TextEdit
            if let hint, NSMaxRange(hint.range)<=doc.text.utf16.count,
               hint.applying(doc.text).utf16.elementsEqual(value.utf16) { edit = hint }
            else { edit = .difference(from:doc.text,to:value,selection:selected) }
            app.recordEdit(doc,edit:edit,prior:pendingEdit?.selection ?? doc.selection,typing:commandEdit == nil)
            app.textChanged(doc,value)
        }
        pendingEdit = nil
        doc.selection = selected
        queueStyle()
        if doc.findShown { find(0,move:false) }
    }
    func textViewDidChangeSelection(_ notification:Notification) {
        guard !styling,!loading,!view.hasMarkedText() else { return }
        selectionUpdated()
    }
    func selectionUpdated() {
        let r = view.selectedRange()
        guard r.location <= view.string.utf16.count else { return }
        doc.selection = r
        let count = r.length>0 ? (view.string as NSString).substring(with:r).count : 0
        if doc.selectionCount != count { doc.selectionCount = count }
        let line = doc.index.line(at:r.location)
        let column = max(0,r.location-doc.index.offset(at:line))+1
        let label = "\(line+1):\(column)"
        if label != doc.cursorLocation { doc.cursorLocation = label }
        if lastEditLine != line && prefs.paragraphFocus { queueStyle() }
        lastEditLine = line
    }
    func textView(_ textView:NSTextView,doCommandBy command:Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        if command == #selector(NSResponder.deleteBackward(_:)),view.selectedRanges.count==1,
           let edit = MarkdownEdit.removeListMarker(text:view.string,selection:view.selectedRange()) {
            apply(edit)
            return true
        }
        if command == #selector(NSResponder.insertNewline(_:)),prefs.smartLists,
           let edit = MarkdownEdit.continuation(text:view.string,selection:view.selectedRange()) {
            apply(edit)
            return true
        }
        let back = command == #selector(NSResponder.insertBacktab(_:))
        if back || command == #selector(NSResponder.insertTab(_:)) {
            if view.selectedRanges.count == 1,
               let edit = SourceIndent.change(view.string,selection:view.selectedRange(),back:back) {
                apply(edit)
            }
            return true
        }
        if command == #selector(NSResponder.cancelOperation(_:)) {
            if app.floatingOutline { app.floatingOutline = false;return true }
            if doc.findShown { app.endFind();return true }
            if app.focus { app.focus = false;return true }
        }
        return false
    }
    func focus() {
        // An outgoing tab may still be fading when the next editor requests focus.
        guard app.active === doc,doc.editor === self,doc.mode != .read else {return}
        view.window?.makeFirstResponder(view)
    }
    func select(_ range:NSRange) { view.setSelectedRange(MarkdownEdit.safe(range,in:view.string)) }

    func apply(_ change:TextEdit, refocus:Bool = true, reveal:Bool = true) {
        guard !view.hasMarkedText() else {return}
        commandEdit = change
        defer {commandEdit = nil}
        guard NSMaxRange(change.range)<=view.string.utf16.count, view.shouldChangeText(in:change.range,replacementString:change.value) else { return }
        view.textStorage?.replaceCharacters(in:change.range,with:change.value)
        select(change.selection)
        view.didChangeText()
        if refocus { focus() }
        if reveal { view.scrollRangeToVisible(view.selectedRange()) }
    }

    func drop(_ urls:[URL]) { DocumentDrop(doc).accept(urls,in:app) }
    func attach(_ bytes:Data) { app.attach(bytes,extension:"png",alt:"图片",to:doc) }

    @objc private func boundsChanged() {
        guard !loading,!styling,!repositioning,Date().timeIntervalSince(lastAutoScroll)>0.12 else { return }
        pendingScroll?.cancel()
        let tick = DispatchWorkItem { [weak self] in self?.report() }
        pendingScroll = tick
        DispatchQueue.main.asyncAfter(deadline:.now()+0.012,execute:tick)
    }

    private func report() {
        guard let scrollView,let layout = view.layoutManager,let box = view.textContainer, !styling,!repositioning else { return }
        let rect = scrollView.contentView.bounds
        let point = NSPoint(x:0,y:max(0,rect.minY-view.textContainerOrigin.y+20))
        let offset = layout.characterIndex(for:point,in:box,fractionOfDistanceBetweenInsertionPoints:nil)
        let line = rect.minY<=1 ? 0 : doc.index.line(at:offset)
        let fraction:Double
        if rect.minY>1,let region = bounds(line:line) {
            fraction = min(0.999,max(0,(point.y-region.minY)/max(1,region.height)))
        } else { fraction = 0 }
        let progress = max(0,rect.minY)/max(1,view.frame.height-rect.height)
        doc.track(side:.edit,line:line,fraction:fraction,progress:progress,sync:prefs.syncScroll)
        if view.string.utf16.count>90000 && abs(line-lastVisible)>12 { lastVisible = line; queueStyle() }
    }

    private func bounds(line:Int) -> NSRect? {
        guard let layout = view.layoutManager,let box = view.textContainer else { return nil }
        let str = view.string as NSString
        let start = min(doc.index.offset(at:line),str.length)
        let range = str.lineRange(for:.init(location:start,length:0))
        if range.length == 0 { return layout.extraLineFragmentRect }
        let glyphs = layout.glyphRange(forCharacterRange:range,actualCharacterRange:nil)
        return layout.boundingRect(forGlyphRange:glyphs,in:box)
    }
    func scroll(to pos:ReadingPosition) {
        guard let scrollView, let region = bounds(line:pos.line) else { return }
        let extent = max(0,view.frame.height-scrollView.contentSize.height)
        var y: CGFloat = view.textContainerOrigin.y + region.minY - 20 + region.height * CGFloat(pos.fraction)
        if pos.progress >= 0.9999 { y = extent }
        else if pos.line == 0 && pos.fraction == 0 { y = 0 }
        lastAutoScroll = Date()
        pendingScroll?.cancel()
        scrollView.contentView.scroll(to:.init(x:0,y:min(extent,max(0,y))))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    func clearSearch() {
        let range = NSRange(location:0,length:view.string.utf16.count)
        view.layoutManager?.removeTemporaryAttribute(.backgroundColor,forCharacterRange:range)
        matches.removeAll()
        searchIndex = -1
    }
    func find(_ delta:Int,move:Bool = true) {
        let prior = searchIndex
        clearSearch()
        let list = MarkdownEdit.matches(view.string,doc.query,exact:doc.matchCase)
        matches = list
        guard !list.isEmpty else { doc.resultText = "0 / 0"; return }
        if delta == 0 || prior == -1 {
            searchIndex = list.firstIndex { $0.location >= view.selectedRange().location } ?? 0
        } else { searchIndex = (prior+delta+list.count)%list.count }
        for item in list.prefix(3000) {
            view.layoutManager?.addTemporaryAttribute(.backgroundColor,value:NSColor.systemYellow.withAlphaComponent(0.27),forCharacterRange:item)
        }
        let selected = list[searchIndex]
        view.layoutManager?.addTemporaryAttribute(.backgroundColor,value:Brand.ink("primary").withAlphaComponent(0.31),forCharacterRange:selected)
        doc.resultText = "\(searchIndex+1) / \(list.count)"
        if move { select(selected); view.scrollRangeToVisible(selected) }
    }
    func replace(all:Bool) {
        guard doc.findShown,!doc.query.isEmpty,!view.hasMarkedText(),
              view.string.utf16.elementsEqual(doc.text.utf16),doc.editor === self else {return}
        let currentMatches = MarkdownEdit.matches(view.string,doc.query,exact:doc.matchCase)
        if currentMatches != matches || !matches.indices.contains(searchIndex) {find(0,move:false)}
        guard !matches.isEmpty else {return}
        if all {
            let current = view.string
            let result = (current as NSString).replacingOccurrences(of:doc.query,with:doc.replacement,options:doc.matchCase ? [.literal] : [.caseInsensitive],range:NSRange(location:0,length:current.utf16.count))
            let count = matches.count
            apply(.init(range:NSRange(location:0,length:current.utf16.count),value:result,selection:NSRange(location:0,length:0)),refocus:false)
            app.notify("已替换 \(count) 处")
        } else if matches.indices.contains(searchIndex) {
            apply(.literal(doc.replacement,range:matches[searchIndex]),refocus:false)
        }
        find(0)
    }
}
