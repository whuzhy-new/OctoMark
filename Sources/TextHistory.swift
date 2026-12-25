import AppKit

/// Undo belongs to the document, never to an NSTextView that SwiftUI can discard.
/// Store just the replaced UTF-16 range and the former text. Consecutive typing
/// coalesces until the caret moves, a command runs, or the writer pauses.
@MainActor
final class TextUndoStep {
    var reverse: TextEdit
    let kind: Kind
    enum Kind { case typing, deleting, command }
    var time: Date
    init(_ value:TextEdit, kind:Kind) {reverse=value;self.kind=kind;time=Date()}
}

extension TextEdit {
    static func difference(from old:String, to new:String, selection:NSRange) -> TextEdit {
        let a = old as NSString, b = new as NSString
        let prefix = a.commonPrefix(with:new,options:.literal).utf16.count
        var lastA = a.length, lastB = b.length
        while lastA > prefix && lastB > prefix {
            let r = a.rangeOfComposedCharacterSequence(at:lastA-1)
            let s = b.rangeOfComposedCharacterSequence(at:lastB-1)
            if r.location<prefix || s.location<prefix || r.length != s.length ||
               !a.substring(with:r).utf16.elementsEqual(b.substring(with:s).utf16) { break }
            lastA = r.location
            lastB = s.location
        }
        return .init(range:NSRange(location:prefix,length:max(0,lastA-prefix)),
                     value:b.substring(with:NSRange(location:prefix,length:max(0,lastB-prefix))),selection:selection)
    }
}

extension Workspace {
    // The literal shortcut belongs to the preceding typing, while applying
    // the format is a separate command. Without this, a second undo can leave
    // a bare "-" or "#" that CommonMark immediately parses as an empty block.
    func recordLiteralInput(_ doc:Manuscript,edit:TextEdit,prior:NSRange) {
        if let last = doc.lastStep, last.kind == .typing, last.reverse.value.isEmpty,
           !doc.undo.canRedo, !doc.undo.isUndoing, !doc.undo.isRedoing,
           prior.length == 0, NSMaxRange(last.reverse.range) == prior.location,
           last.reverse.range == edit.range, -last.time.timeIntervalSinceNow < 0.82 {
            last.reverse.range.length = edit.value.utf16.count
            doc.lastStep = nil
        } else {
            recordEdit(doc,edit:edit,prior:prior,typing:false)
        }
    }

    func recordEdit(_ doc:Manuscript, edit:TextEdit, prior:NSRange, typing:Bool, original:String? = nil) {
        let text = (original ?? doc.text) as NSString
        guard edit.range.location != NSNotFound, NSMaxRange(edit.range)<=text.length else { return }
        let removed = text.substring(with:edit.range)
        if edit.value.utf16.elementsEqual(removed.utf16) {return}
        let reverse = TextEdit(range:.init(location:edit.range.location,length:edit.value.utf16.count),
                               value:removed,selection:prior)
        var kind = TextUndoStep.Kind.command
        let normal = !doc.undo.isUndoing && !doc.undo.isRedoing
        if typing && normal && prior.length == 0 {
            if removed.isEmpty && edit.value.count == 1 && !edit.value.contains("\n") {kind = .typing}
            if edit.value.isEmpty && removed.count == 1 && !removed.contains("\n") {kind = .deleting}
        }
        if let last = doc.lastStep, last.kind == kind, !doc.undo.canRedo, -last.time.timeIntervalSinceNow<0.82 {
            if kind == .typing && NSMaxRange(last.reverse.range) == edit.range.location {
                last.reverse.range.length += reverse.range.length
                last.time = Date()
                return
            }
            if kind == .deleting && last.reverse.range.location == NSMaxRange(edit.range) {
                last.reverse.range.location = edit.range.location
                last.reverse.value = removed + last.reverse.value
                last.time = Date()
                return
            }
        }
        let step = TextUndoStep(reverse,kind:kind)
        doc.lastStep = kind == .command ? nil : step
        if normal { doc.undo.beginUndoGrouping() }
        doc.undo.registerUndo(withTarget:doc) { [weak self] d in
            guard let self, NSMaxRange(step.reverse.range)<=d.text.utf16.count else {return}
            self.applyBuffer(d,edit:step.reverse)
        }
        if normal {doc.undo.endUndoGrouping()}
    }

    func applyBuffer(_ doc:Manuscript,edit input:TextEdit) {
        let edit = input.value.utf8.contains(13) ? TextEdit.literal(input.value,range:input.range) : input
        guard edit.range.location != NSNotFound, NSMaxRange(edit.range) <= doc.text.utf16.count else {return}
        recordEdit(doc,edit:edit,prior:doc.selection,typing:false)
        doc.selection = edit.selection
        textChanged(doc,edit.applying(doc.text))
        doc.editor?.reflectBuffer(edit)
        doc.reader?.reflectBuffer()
    }
}
