import SwiftUI
import UniformTypeIdentifiers

extension Workspace {
    @discardableResult
    func open(_ input: URL, mode: DisplayMode? = nil, history: Bool = true, remember: Bool = true) -> Manuscript? {
        guard input.isFileURL else { return nil }
        let url = input.normalized
        if (try? url.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) == true { addFolder(url); return nil }
        if let old = docs.first(where:{ $0.url.path == url.path }) {
            activate(old,history:history,remember:remember)
            if let mode { setMode(mode) }
            return old
        }
        guard url.isTextFile else { fail("请选择 .md、.markdown 或 .txt 等纯文本文件。"); return nil }
        do {
            let draft = library.readDraft(url)
            let raw: Data?
            do { raw = try TextSource.read(url) } catch {
                guard draft != nil else { throw error }
                raw = nil
            }
            let data = raw ?? draft!.baseline
            var source: TextSource
            if let draft { source = .init(text:draft.text,format:draft.format) }
            else { source = try TextSource.load(data) }
            let view = mode ?? (remember ? nil : shelf.modes[url.path]) ?? prefs.openMode
            let item = Manuscript(url:url,source:source,data:draft?.baseline ?? data,mode:view,position:shelf.positions[url.path] ?? .init())
            if let draft {
                if raw == (try? draft.format.bytes(draft.text)) && raw != nil {
                    library.clearDraft(url)
                    item.baseline = data
                } else {
                    item.dirty = true
                    item.draftSaved = true
                    item.conflict = raw != draft.baseline
                }
            }
            docs.append(item)
            activate(item, history:history, remember:remember)
            return item
        } catch {
            fail("未打开「\(url.lastPathComponent)」。\(error.localizedDescription)")
            return nil
        }
    }

    func activate(_ doc: Manuscript, history: Bool = true, remember: Bool = true) {
        if let from = active, from !== doc {
            if let notice = toast, !notice.error, notice.action == nil {toast = nil}
            from.readingStyles = nil
            capture(from)
            flush(from)
            if history { goBack = Array((goBack+[from.url]).suffix(50)); goForward.removeAll() }
        }
        if doc !== active {floatingOutline = false}
        active = doc
        revealGroup(of:doc.id)
        closedTabs.removeAll { $0.path == doc.url.path }
        if remember {
            recent = Array(([doc.url.path] + recent.filter { $0 != doc.url.path }).prefix(40))
            var parent = doc.url.deletingLastPathComponent()
            while parent.path != "/" && !parent.path.isEmpty {
                collapsed.remove(parent.path)
                parent.deleteLastPathComponent()
            }
        }
        if isBooted { checkDisk(doc) }
        scheduleState()
    }

    /// Only disambiguate collisions. Keep the shortest meaningful suffix of the folder.
    func tabTitle(_ doc:Manuscript) -> String {
        let peers = docs.filter{$0 !== doc && $0.displayName.localizedCaseInsensitiveCompare(doc.displayName) == .orderedSame}
        guard !peers.isEmpty else {return doc.displayName}
        let same = peers.filter{$0.url.lastPathComponent.localizedCaseInsensitiveCompare(doc.url.lastPathComponent) == .orderedSame}
        guard !same.isEmpty else {return doc.url.lastPathComponent}
        let base = peers.count == same.count ? doc.displayName:doc.url.lastPathComponent
        let parts = doc.url.deletingLastPathComponent().pathComponents
        var length = 1
        while length<parts.count && same.contains(where:{$0.url.deletingLastPathComponent().pathComponents.suffix(length) == parts.suffix(length)}) {length += 1}
        return base + " · " + parts.suffix(length).joined(separator:"/")
    }
    func navigate(back: Bool) {
        let target = back ? goBack.popLast() : goForward.popLast()
        guard let target else { return }
        let from = active
        if open(target,history:false) != nil, let from {
            if back { goForward.append(from.url) } else { goBack.append(from.url) }
        }
    }

    func setMode(_ mode: DisplayMode) {
        guard let doc = active else { return }
        if doc.mode != mode {
            let wasReading = doc.mode == .read
            floatingOutline = false
            let wasTyping = doc.readingStyles != nil
            doc.readingStyles = nil
            doc.mode = mode
            doc.lastScroll = nil
            if wasReading && !wasTyping && mode != .read && abs(doc.index.line(at:doc.selection.location) - doc.visibleLine) > 8 {
                doc.selection = NSRange(location:doc.index.offset(at:doc.visibleLine),length:0)
            }
            if doc.findShown {
                doc.resultText = ""
                DispatchQueue.main.async { [weak self, weak doc] in
                    guard let self,let doc,self.active === doc,doc.findShown else {return}
                    self.find(0)
                }
            }
            scheduleState()
        }
        if mode != .read && !doc.findShown {
            DispatchQueue.main.async { doc.editor?.focus() }
        }
    }

    func start(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        var failed = [String]()
        for url in urls {
            if (try? url.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) == true { addFolder(url) }
            else if open(url) == nil { failed.append(url.lastPathComponent) }
        }
        if urls.count > 1 && !failed.isEmpty {
            fail("已打开 \(urls.count - failed.count) 项，另有 \(failed.count) 项无法打开。\(failed.prefix(4).joined(separator:"、"))")
        }
    }

    func chooseFiles(folder: Bool = false) {
        let picker = NSOpenPanel()
        picker.canChooseFiles = !folder
        picker.canChooseDirectories = true
        picker.allowsMultipleSelection = true
        picker.prompt = "打开"
        if !folder { picker.allowedContentTypes = TextSource.extensions.compactMap { UTType(filenameExtension:$0) } + [.plainText] }
        if picker.runModal() == .OK { start(picker.urls) }
    }

    func reservedDocument(_ target:URL) -> Bool {
        library.hasDraft(target) || docs.contains(where:{$0.url.path==target.path})
    }
    func retrySave(_ doc:Manuscript) {
        if doc.draftIssue != nil { _ = flush(doc) }
        else { _ = save(doc) }
    }
    func newDocument(_ folder: URL? = nil, text: String = "", name: String = "未命名") {
        let target = Library.unique(name,in:folder ?? library.files,reserved:reservedDocument)
        do {
            try TextSource.Format().bytes(text).write(to:target,options:.withoutOverwriting)
            _ = open(target,mode:prefs.openMode)
            rescan()
        } catch { fail("新建失败。\(error.localizedDescription)") }
    }

    func textChanged(_ doc: Manuscript, _ value: String) {
        guard !doc.text.utf16.elementsEqual(value.utf16) else { return }
        doc.changed(value)
        doc.saveWork?.cancel()
        let task = DispatchWorkItem { [weak self,weak doc] in
            if let self, let doc { self.flush(doc) }
        }
        doc.saveWork = task
        DispatchQueue.main.asyncAfter(deadline:.now()+0.48,execute:task)
    }

    @discardableResult func flush(_ doc: Manuscript) -> Bool {
        doc.saveWork?.cancel()
        guard doc.dirty else { return true }
        if prefs.autoSave && doc.url.isInside(library.files) && !doc.conflict && doc.problem == nil {
            if save(doc,manual:false) { return true }
        }
        if doc.draftSaved { return true }
        do {
            try library.saveDraft(doc.recovery)
            doc.draftSaved = true
            doc.draftIssue = nil
            return true
        } catch {
            doc.draftIssue = "草稿保存失败。\(error.localizedDescription)"
            fail(doc.draftIssue!)
            return false
        }
    }

    @discardableResult func save(_ doc: Manuscript, manual: Bool = true) -> Bool {
        doc.saveWork?.cancel()
        if doc.conflict {
            if manual { showConflict(doc) }
            return false
        }
        do {
            if !doc.dirty {
                checkDisk(doc)
                if doc.conflict { if manual { showConflict(doc) }; return false }
                if manual { notify("已保存") }
                return true
            }
            switch try library.save(doc.text,to:doc.url,format:doc.format,baseline:doc.baseline,manual:manual) {
            case .ok(let data):
                doc.baseline = data
                doc.dirty = false
                doc.draftSaved = false
                doc.writeIssue = nil
                doc.draftIssue = nil
                library.clearDraft(doc.url)
                if manual { notify("已保存「\(doc.url.lastPathComponent)」") }
                return true
            case .missing, .changed:
                doc.conflict = true
                if manual { showConflict(doc) }
            }
        } catch {
            doc.writeIssue = error.localizedDescription
            if manual { fail("保存失败。\(error.localizedDescription)") }
        }
        if !doc.draftSaved {
            do { try library.saveDraft(doc.recovery); doc.draftSaved = true; doc.draftIssue = nil }
            catch { doc.draftIssue = "草稿也未能保存，请立即另存。\(error.localizedDescription)";fail(doc.draftIssue!) }
        }
        return false
    }

    func checkDisk(_ doc: Manuscript) {
        do {
            let value = try TextSource.read(doc.url)
            guard value != doc.baseline else {
                if doc.conflict { doc.conflict = false }
                return
            }
            if doc.dirty { doc.conflict = true; return }
            let source = try TextSource.load(value)
            // A clean buffer can follow other editors. Keep our previous revision in history.
            try library.archive(doc.baseline,for:doc.url,force:true)
            replaceFromDisk(doc,source:source,data:value)
            notify("已载入外部修改")
        } catch {
            doc.conflict = true
            if !doc.dirty {
                doc.dirty = true
                _ = flush(doc)
            }
        }
    }

    func replaceFromDisk(_ doc: Manuscript, source: TextSource, data: Data) {
        doc.text = source.text
        doc.revision += 1
        doc.baseline = data
        doc.format = source.format
        doc.dirty = false
        doc.draftSaved = false
        doc.writeIssue = nil
        doc.draftIssue = nil
        doc.conflict = false
        doc.index = .make(source.text)
        doc.selection = NSRange(location:min(doc.selection.location,source.text.utf16.count),length:0)
        doc.undo.removeAllActions()
        doc.lastStep = nil
        library.clearDraft(doc.url)
    }

    func keepDisk(_ doc: Manuscript) {
        do {
            let data = try TextSource.read(doc.url)
            let source = try TextSource.load(data)
            try library.archive(try doc.format.bytes(doc.text),for:doc.url,force:true)
            replaceFromDisk(doc,source:source,data:data)
            notify("已载入磁盘版，原稿保留在版本历史中")
        } catch { fail(error.localizedDescription) }
    }

    func restore(_ doc: Manuscript, text: String) {
        do {
            try library.archive(try doc.format.bytes(doc.text),for:doc.url,force:true)
            doc.undo.removeAllActions()
            doc.lastStep = nil
            doc.selection = MarkdownEdit.safe(doc.selection,in:text)
            textChanged(doc,text)
            notify("已恢复所选版本，原内容保留在历史中")
        } catch { fail("无法保留当前文稿。\(error.localizedDescription)") }
    }

    func close(_ doc: Manuscript) {
        guard flush(doc) else { return }
        if doc.dirty && !doc.url.isInside(library.files) {
            notify("已保留本地草稿，原文件未更改")
        }
        closedTabs = Array((closedTabs.filter{$0 != doc.url}+[doc.url]).suffix(30))
        discardTab(doc)
    }

    func reopenTab() {
        while let url = closedTabs.popLast() {
            if fm.fileExists(atPath:url.path) || library.readDraft(url) != nil {
                open(url,mode:shelf.modes[url.path])
                return
            }
        }
        notify("没有可以恢复的标签页")
    }
    func discardTab(_ doc: Manuscript) {
        guard let i = docs.firstIndex(where: { $0 === doc }) else { return }
        doc.saveWork?.cancel()
        capture(doc)
        docs.remove(at:i)
        detachTab(doc.id)
        if doc === active {
            active = docs.isEmpty ? nil : docs[min(i,docs.count-1)]
            if let active { revealGroup(of:active.id) }
        }
        scheduleState()
    }

    func flushAll() -> Bool {
        let results = docs.map { flush($0) }
        persist()
        return !results.contains(false)
    }
}
