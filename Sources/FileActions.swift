import AppKit
import UniformTypeIdentifiers

/// Capture the destination and insertion point before asynchronous drop decoding.
/// Switching tabs or moving the caret cannot redirect a pending attachment.
@MainActor struct DocumentDrop {
    private weak var recipient:Manuscript?
    private let selection:NSRange?
    private let revision:Int?
    private let lead:String
    init(_ doc:Manuscript?) {
        recipient = doc
        if let doc, doc.mode == .read {
            // An inactive reading position is a scroll bookmark. It must
            // never replace a text selection left over from an earlier edit.
            let target = doc.imageInsertion
            selection = target.range
            lead = target.lead
        } else {
            selection = doc?.editor?.view?.selectedRange() ?? doc?.selection
            lead = ""
        }
        revision = doc?.revision
    }
    func accept(_ urls:[URL],in app:Workspace) {
        var documents = [URL]()
        var point = selection
        var prefix = lead
        let eligible = recipient?.revision == revision
        var failed = false
        for url in urls {
            if UTType(filenameExtension:url.pathExtension)?.conforms(to:.image) == true {
                guard let doc = recipient,eligible,app.docs.contains(where:{$0 === doc}) else {failed=true;continue}
                let rev = doc.revision
                app.addImage(from:url,to:doc,at:point,lead:prefix)
                if rev != doc.revision {prefix = ""}
                point=doc.selection
            } else {documents.append(url)}
        }
        if !documents.isEmpty {app.start(documents)}
        if failed {app.fail("文稿已关闭或内容有变化，请重新拖入图片。")}
    }
}

extension Manuscript {
    var imageInsertion:(range:NSRange,lead:String) {
        guard mode == .read else {return (selection,"")}
        if readingStyles != nil {return (selection,readingGap)}
        let end = text.utf16.count - (text.hasSuffix("\n") ? 1 : 0)
        return (NSRange(location:end,length:0),end==0 || text.hasSuffix("\n\n") ? "" : "\n\n")
    }
}

extension Workspace {
    func askRename(_ url: URL) { renameTarget = url; modal = .rename }
    func askNewFolder(in url: URL? = nil) { targetFolder = url ?? library.files; modal = .newFolder }

    func validateName(_ value: String) throws -> String {
        let name = value.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains(":"), name.utf8.count <= 230 else {
            throw FileFailure("名称需在 230 字节以内，不能以点开头或包含 / 和冒号。")
        }
        return name
    }

    func makeFolder(_ value: String) throws {
        let folder = targetFolder ?? library.files
        let name = try validateName(value)
        let new = folder.appendingPathComponent(name)
        try fm.createDirectory(at:new,withIntermediateDirectories:false)
        collapsed.remove(folder.path)
        rescan()
    }

    func rename(_ value: String) throws {
        guard let old = renameTarget else { return }
        var name = try validateName(value)
        let folder = old.deletingLastPathComponent()
        if !name.lowercased().hasSuffix("."+old.pathExtension.lowercased()) { name += "."+old.pathExtension }
        let dest = folder.appendingPathComponent(name)
        if dest == old { return }
        guard !reservedDocument(dest) else { throw FileFailure("同名文稿已打开或仍有本地草稿。请换个名称，或先处理原草稿。") }
        guard !fm.fileExists(atPath:dest.path) else { throw FileFailure("这里已有同名文件，请换个名称。") }
        let doc = docs.first { $0.url.path == old.path }
        if let doc {
            checkDisk(doc)
            guard !doc.conflict && flush(doc) else { throw FileFailure("请先处理原文件的修改冲突。") }
        }
        // Write a verified replacement draft before touching the original path.
        let pending = library.readDraft(old)
        if library.hasDraft(old) && pending == nil {throw FileFailure("无法读取原草稿。已保留文稿和草稿，请先恢复草稿。")}
        if var draft = pending {
            draft.path = dest.path
            try library.saveDraft(draft,exclusive:true)
        }
        do { try fm.moveItem(at:old,to:dest) }
        catch {
            if pending != nil {library.clearDraft(dest)}
            throw error
        }
        library.moveHistory(from:old,to:dest)
        if pending != nil {library.clearDraft(old)}
        doc?.url = dest
        favorites = favorites.map { $0 == old.path ? dest.path : $0 }
        recent = recent.map { $0 == old.path ? dest.path : $0 }
        closedTabs = closedTabs.map { $0 == old ? dest : $0 }
        goBack = goBack.map { $0 == old ? dest : $0 }
        goForward = goForward.map { $0 == old ? dest : $0 }
        shelf.changePath(old.path,to:dest.path)
        rescan()
        scheduleState()
    }

    func duplicate(_ doc: Manuscript) {
        let parent = doc.url.deletingLastPathComponent()
        let url = Library.unique(doc.displayName+" 副本",in:parent,extension:doc.url.pathExtension,reserved:reservedDocument)
        do {
            try doc.format.bytes(doc.text).write(to:url,options:.withoutOverwriting)
            open(url,mode:.edit)
            rescan()
        } catch { fail("无法在同一文件夹创建副本。\(error.localizedDescription)") }
    }

    func saveCopy(_ doc: Manuscript, switchToCopy: Bool = true) {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = doc.displayName + (doc.conflict ? " 副本" : "") + ".md"
        panel.prompt = switchToCopy ? "另存为" : "导出"
        panel.allowedContentTypes = [UTType(filenameExtension:"md") ?? .plainText]
        let images = NSButton(checkboxWithTitle:"复制文稿目录中的引用图片",target:nil,action:nil)
        images.state = .on
        images.sizeToFit()
        if doc.text.contains("![") {panel.accessoryView = images}
        guard panel.runModal() == .OK, let dest = panel.url?.normalized else { return }
        if dest.path == doc.url.path { _ = save(doc); return }
        guard !library.hasDraft(dest),!docs.contains(where:{ $0.url.path == dest.path && $0.hasEdits }) else {
            fail("目标文稿有未保存的修改。请先保存它或选择其他位置。"); return
        }
        do {
            if fm.fileExists(atPath:dest.path) {
                try library.archive(try TextSource.read(dest),for:dest,force:true)
            }
            let copy = try MarkdownCopy.write(doc.text,from:doc.url,to:dest,withImages:images.state == .on)
            if let current = docs.first(where:{$0.url.path == dest.path}) { checkDisk(current) }
            if switchToCopy {
                if doc.conflict {
                    doc.saveWork?.cancel()
                    library.clearDraft(doc.url)
                    discardTab(doc)
                }
                open(dest,mode:doc.mode)
            }
            rescan()
            let details = copy.count == 0 ? "" : " 和 \(copy.count) 张图片"
            let missing = copy.skipped == 0 ? "" : "，\(copy.skipped) 张图片未复制"
            notify("已保存「\(dest.lastPathComponent)」"+details+missing,error:copy.skipped>0,actionLabel:"显示") { self.reveal(dest) }
        } catch { fail("无法另存。\(error.localizedDescription)") }
    }

    func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }

    func trash(_ url: URL) {
        guard url.isInside(library.files) else { return }
        let doc = docs.first { $0.url == url }
        if doc == nil && library.hasDraft(url) {
            fail("这篇文稿有草稿。请打开并处理草稿后再移到废纸篓。")
            return
        }
        if let doc {
            if doc.dirty && !save(doc) { return }
            checkDisk(doc)
            if doc.conflict { showConflict(doc);return }
        }
        do {
            var result: NSURL?
            #if OCTOMARK_QA
            let temp = library.root.appendingPathComponent(UUID().uuidString + ".md")
            try fm.moveItem(at:url,to:temp)
            result = temp as NSURL
            #else
            try fm.trashItem(at:url,resultingItemURL:&result)
            #endif
            if let doc { discardTab(doc) }
            let star = favorites.contains(url.path)
            favorites.removeAll { $0 == url.path }
            recent.removeAll { $0 == url.path }
            closedTabs.removeAll { $0 == url }
            goBack.removeAll { $0 == url }
            goForward.removeAll { $0 == url }
            rescan()
            if let path = result as URL? {
                notify("已移到废纸篓",actionLabel:"撤销") { [weak self] in
                    guard let self else { return }
                    do {
                        try self.fm.moveItem(at:path,to:url)
                        if star { self.toggleStar(url) }
                        self.rescan()
                        self.open(url)
                    } catch { self.fail("请在 Finder 废纸篓中恢复文稿。\(error.localizedDescription)") }
                }
            } else { notify("已移到废纸篓") }
        } catch { fail(error.localizedDescription) }
    }

    func copy(_ value: String, as type: NSPasteboard.PasteboardType = .string, message: String = "已复制") {
        let board = pasteboard
        board.clearContents()
        if board.setString(value,forType:type) { notify(message) } else { fail("无法写入剪贴板。") }
    }

    func follow(_ target: String, from doc: Manuscript, wiki: Bool = false) {
        let parts = target.split(separator:"#",maxSplits:1,omittingEmptySubsequences:false)
        let original = String(parts.first ?? "")
        let file = original.removingPercentEncoding ?? original
        let heading = parts.count > 1 ? (String(parts[1]).removingPercentEncoding ?? String(parts[1])) : ""
        let dest: Manuscript
        if !wiki, let url = URL(string:target), let scheme = url.scheme?.lowercased() {
            guard ["https","http","mailto"].contains(scheme) else { fail("无法打开这种链接。"); return }
            NSWorkspace.shared.open(url)
            return
        } else if file.isEmpty { dest = doc }
        else {
            let filename = wiki && !URL(fileURLWithPath:file).isTextFile ? file + ".md" : file
            let relative = doc.url.deletingLastPathComponent().appendingPathComponent(filename).normalized
            let match = wiki ? allURLs.first { $0.lastPathComponent.localizedCaseInsensitiveCompare(filename) == .orderedSame } : nil
            let url = fm.fileExists(atPath:relative.path) ? relative : (match ?? relative)
            guard url.isTextFile && fm.fileExists(atPath:url.path) else {
                if wiki && !file.contains("/") && !file.hasPrefix(".") {
                    notify("未找到「\(file)」",actionLabel:"新建") {
                        self.newDocument(text:"# \(file)\n\n", name:URL(fileURLWithPath:filename).stem)
                    }
                } else { fail("找不到可阅读的文稿「\(file)」。") }
                return
            }
            guard let next = open(url,mode:doc.mode) else { return }
            dest = next
        }
        guard !heading.isEmpty else { return }
        let label = heading.replacingOccurrences(of:"-",with:" ").lowercased()
        if let h = dest.index.headings.first(where:{ $0.title.lowercased() == heading.lowercased() || $0.title.lowercased() == label }) {
            dest.jump(line:h.line,select:true)
        } else { dest.bookmark = heading; dest.reader?.anchor(heading) }
    }

    func pickImage(_ doc: Manuscript) {
        let point = doc.imageInsertion, revision = doc.revision
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png,.jpeg,.gif,.tiff,.webP,.heic,.svg]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard doc.revision == revision else {notify("文稿已更改，请重新选择插入位置");return}
        addImage(from:url,to:doc,at:point.range,lead:point.lead)
    }

    func pasteImage(to doc:Manuscript) {
        let bytes:Data?
        if let png = pasteboard.data(forType:.png) {bytes = png}
        else if let data = pasteboard.data(forType:.tiff), let rep = NSBitmapImageRep(data:data) {
            bytes = rep.representation(using:.png,properties:[:])
        } else {bytes = nil}
        guard let bytes, bytes.count < 32_000_000 else {fail("请粘贴小于 32 MB 的图片。");return}
        let point = doc.imageInsertion
        attach(bytes,extension:"png",alt:"图片",to:doc,at:point.range,lead:point.lead)
    }

    func addImage(from url: URL,to doc: Manuscript,at selection:NSRange? = nil,lead:String = "") {
        do {
            guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0) < 32_000_000 else { throw FileFailure("请先将图片压缩到 32 MB 以内。") }
            let data = try Data(contentsOf:url)
            if ["png","jpeg","jpg","gif","webp","svg"].contains(url.pathExtension.lowercased()) {
                attach(data,extension:url.pathExtension,alt:url.stem,to:doc,at:selection,lead:lead)
            } else if let rep = NSBitmapImageRep(data:data), let png = rep.representation(using:.png,properties:[:]) {
                attach(png,extension:"png",alt:url.stem,to:doc,at:selection,lead:lead)
            } else { fail("无法解码这张图片。") }
        } catch { fail(error.localizedDescription) }
    }

    func attach(_ data: Data, extension ext: String, alt: String, to doc: Manuscript,at selection:NSRange? = nil,lead:String = "") {
        guard docs.contains(where:{$0 === doc}), doc.editor?.view.hasMarkedText() != true else {fail("请先结束当前输入，再插入图片。");return}
        let parent = doc.url.deletingLastPathComponent()
        let folder = parent.appendingPathComponent("assets",isDirectory:true)
        do {
            guard folder.isInside(parent) && ["png","jpeg","jpg","gif","webp","svg"].contains(ext.lowercased()) else {
                throw FileFailure("图片目录不可用，请检查同级的 assets 文件夹。")
            }
            try fm.createDirectory(at:folder,withIntermediateDirectories:true)
            let file = Library.unique("image-" + UUID().uuidString.prefix(10),in:folder,extension:ext)
            try data.write(to:file,options:.withoutOverwriting)
            let label = alt.replacingOccurrences(of:"]",with:"").replacingOccurrences(of:"[",with:"")
            let edit = MarkdownEdit.apply(.insert(lead+"![\(label)](assets/\(file.lastPathComponent))"),text:doc.text,selection:selection ?? doc.selection)
            if doc.mode == .read && active === doc {doc.readingStyles = []}
            if let editor = doc.editor {editor.apply(edit,refocus:doc === active)}
            else {applyBuffer(doc,edit:edit);doc.reader?.focusPaper()}
            notify("图片已存入同级 assets 文件夹")
        } catch { fail("图片未插入。\(error.localizedDescription)") }
    }
}
