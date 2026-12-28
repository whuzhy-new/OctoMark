import SwiftUI

extension Workspace {
    func performHistory(redo:Bool) {
        let responder = NSApp.keyWindow?.firstResponder
        // Standard AppKit fields (sheet names, search, replacement) keep their own history.
        let isField = (responder as? NSTextView)?.isFieldEditor == true || modal != nil
        let manager = isField ? responder?.undoManager : active?.undo
        if redo {manager?.redo()} else {manager?.undo()}
    }
    func format(_ action: EditAction) {
        guard let doc = active else { return }
        if doc.mode == .read {
            if let reader = doc.reader {
                if doc.readingStyles?.contains("code") == true {return}
                let marker: String?
                switch action {
                case .bold: marker = "**"
                case .italic: marker = "*"
                case .highlight: marker = "=="
                case .strike: marker = "~~"
                default: marker = nil
                }
                if let marker {
                    reader.focusPaper()
                    reader.invoke("return window.paperAPI.format(marker, caret, length)",
                                  ["marker":marker,"caret":doc.selection.location,"length":doc.selection.length])
                    return
                }
            }
        }
        var source = doc.text, selection = doc.selection
        if doc.mode == .read && !doc.readingGap.isEmpty && selection.length == 0 &&
            selection.location == source.utf16.count - (source.hasSuffix("\n") ? 1 : 0) {
            let gap = TextEdit.literal(doc.readingGap,range:selection)
            source = gap.applying(source)
            selection = gap.selection
        }
        // Inserting from a sheet must never tear the current row in half.
        if case .table = action,let end=SourceIndent.tableEnd(source,at:selection.location) {
            selection=NSRange(location:end,length:0)
        }
        var change = MarkdownEdit.apply(action,text:source,selection:selection,reading:doc.mode == .read)
        if doc.mode == .read {
            if case .code = action {
                change.selection = NSRange(location:change.range.location+change.value.utf16.count,length:0)
            }
            if source.utf16.count != doc.text.utf16.count {
                change = .difference(from:doc.text,to:change.applying(source),selection:change.selection)
            }
            // A native menu or sheet may have taken focus. Return to the
            // mapped reading selection after the edit instead of changing modes.
            if doc.readingStyles == nil { doc.readingStyles = [] }
            applyBuffer(doc,edit:change)
            doc.reader?.focusPaper()
            return
        }
        if let editor = doc.editor { editor.apply(change) }
        else {
            applyBuffer(doc,edit:change)
            DispatchQueue.main.async { doc.editor?.focus() }
        }
    }
    func tableAction(_ action:String) {
        guard let doc=active,modal==nil else {return}
        let at=doc.selection.location
        guard let change=SourceIndent.table(doc.text,at:at,action:action) else {
            if SourceIndent.tableEnd(doc.text,at:at)==nil {notify("请先将光标放进表格")}
            else if action=="row-delete" || action=="col-delete" {notify("最后一行或一列请用「删除表格」移除")}
            return
        }
        if doc.mode == .read {
            if doc.readingStyles==nil {doc.readingStyles=[]}
            applyBuffer(doc,edit:change)
            doc.reader?.focusPaper()
        }else if let editor=doc.editor {
            editor.apply(change)
        }else {
            applyBuffer(doc,edit:change)
        }
    }
    func toggleTask(line:Int,checked:Bool) {
        toggleTasks(lines:[line],checked:checked)
    }
    func toggleTasks(lines:Set<Int>,checked:Bool) {
        guard let doc = active,var edit = MarkdownEdit.toggle(doc.text,lines:lines,checked:checked) else { return }
        edit.selection = doc.selection
        if let editor = doc.editor { editor.apply(edit,refocus:false,reveal:false) }
        else { applyBuffer(doc,edit:edit) }
    }
    func askLink() {
        guard let d = active else { return }
        newLinkText = (d.text as NSString).substring(with:MarkdownEdit.safe(d.selection,in:d.text))
        modal = .link
    }
    func beginFind(replace:Bool = false) {
        guard let doc = active else { return }
        let selected = (doc.text as NSString).substring(with:MarkdownEdit.safe(doc.selection,in:doc.text))
        if !selected.isEmpty && selected.utf16.count<120 && !selected.contains("\n") && doc.mode != .read { doc.query = selected }
        doc.findShown = true
        doc.replaceShown = replace
        DispatchQueue.main.async { self.find(0); NotificationCenter.default.post(name:.focusFind,object:nil) }
    }
    func find(_ delta:Int) {
        guard let doc = active else { return }
        if doc.mode == .read { doc.reader?.find(delta) }
        else { doc.editor?.find(delta) }
    }
    func replaceFound(all:Bool) {
        guard let doc = active else {return}
        if doc.mode == .read {doc.reader?.replace(all:all)}
        else {doc.editor?.replace(all:all)}
    }
    func endFind() {
        guard let doc = active else { return }
        doc.findShown = false
        doc.editor?.clearSearch()
        doc.reader?.clearFind()
        doc.editor?.focus()
    }
    func cycleTab(_ direction:Int) {
        guard let active,let i = docs.firstIndex(where:{ $0 === active }),docs.count>1 else { return }
        activate(docs[(i+docs.count+direction)%docs.count])
    }
    func dismissFocus() {
        if let keys=NSApp.keyWindow?.firstResponder as? ListKeys {keys.cancelOperation(nil);return}
        if floatingOutline { floatingOutline = false; return }
        if active?.findShown == true { endFind() }
        else if focus { focus = false }
        else if toast != nil { toast = nil }
    }
}
extension Notification.Name {
    static let focusFind = Notification.Name("OctoMark.focusFind")
}
