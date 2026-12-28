import SwiftUI

enum ListAction { case open, copy, star, close, space }

/// A list owns keyboard input only while its own responder has focus.
/// In particular, no window-wide event monitor intercepts a text selection.
@MainActor final class ListKeys:NSView {
    #if OCTOMARK_QA
    weak var observed:AnyObject?
    #endif
    var perform:(ListAction)->Bool = {_ in false}
    var all:()->Void = {}
    var step:(Int,Bool,Bool)->Void = {_,_,_ in}
    var clear:()->Void = {}
    var clearOnBlur = true
    var horizontal = false
    override var acceptsFirstResponder:Bool {true}
    override func hitTest(_ point:NSPoint) -> NSView? {nil}
    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else {return false}
        DispatchQueue.main.async { [weak self] in
            guard let self,self.clearOnBlur,self.window?.firstResponder !== self else {return}
            self.clear()
        }
        return true
    }
    override func cancelOperation(_ sender:Any?) {
        clear()
        if window?.firstResponder === self {window?.makeFirstResponder(nil)}
    }
    override func selectAll(_ sender:Any?) {all()}
    @objc func copy(_ sender:Any?) { _ = perform(.copy) }
    static func route(_ action:ListAction) -> Bool {
        guard let keys = NSApp.keyWindow?.firstResponder as? ListKeys else {return false}
        return keys.perform(action)
    }
    private func shortcut(_ event:NSEvent) -> Bool {
        guard window?.firstResponder === self,
              event.modifierFlags.intersection([.command,.option,.control,.shift]) == .command else {return false}
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "a": all();return true
        case "c": return perform(.copy)
        case "d": return perform(.star)
        case "w": return perform(.close)
        default: return false
        }
    }
    override func performKeyEquivalent(with event:NSEvent) -> Bool {
        shortcut(event) || super.performKeyEquivalent(with:event)
    }
    override func keyDown(with event:NSEvent) {
        if shortcut(event) {return}
        let flags = event.modifierFlags.intersection([.command,.control,.shift,.option])
        let previous:UInt16 = horizontal ? 123 : 126
        let next:UInt16 = horizontal ? 124 : 125
        if !flags.contains(.control), !flags.contains(.option),
           event.keyCode == previous || event.keyCode == next {
            step(event.keyCode == previous ? -1 : 1,flags.contains(.shift),flags.contains(.command))
            return
        }
        if flags.isEmpty {
            switch event.keyCode {
            case 53: cancelOperation(nil);return
            case 36,76: _ = perform(.open);return
            case 49: if perform(.space) {return}
            default: break
            }
        }
        super.keyDown(with:event)
    }
}

@MainActor final class ListChoice<ID:Hashable>:ObservableObject {
    @Published private(set) var value = RowSelection<ID>()
    let clearOnBlur:Bool
    init(clearOnBlur:Bool = true) {self.clearOnBlur=clearOnBlur}
    fileprivate weak var keys:ListKeys?
    fileprivate(set) var order:[ID] = []
    var selected:[ID] {value.ordered(in:order)}
    func includes(_ id:ID, fallback:Bool = false) -> Bool {
        value.engaged ? value.members.contains(id) : fallback
    }
    func targets(_ id:ID) -> [ID] {
        value.members.contains(id) && value.members.count > 1 ? selected : [id]
    }
    var target:ID? {
        if let lead=value.lead,value.members.contains(lead) {return lead}
        return order.first(where:value.members.contains)
    }
    func clear() {
        if value.engaged {value = .init()}
        if let keys,keys.window?.firstResponder === keys {keys.window?.makeFirstResponder(nil)}
    }
    func reconcile(_ order:[ID]) {
        var updated = value
        updated.reconcile(order)
        if updated != value {
            if updated.engaged {value = updated}
            else {clear()}
        }
    }
    // A plain click retains the row's original action. Modifier clicks only
    // change selection and must never open a file, jump or check a task.
    @discardableResult
    func click(_ id:ID,current:ID? = nil,flags:NSEvent.ModifierFlags? = nil) -> Bool {
        let modifiers = flags ?? NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
        let command = modifiers.contains(.command),shift = modifiers.contains(.shift)
        guard order.contains(id) else { return !command && !shift }
        if let keys,keys.window?.firstResponder !== keys {keys.window?.makeFirstResponder(keys)}
        var next = value
        next.choose(id,in:order,current:current,command:command,shift:shift)
        value = next
        return !command && !shift
    }
    // A modified click on a row's accessory has the same selection semantics
    // as its title. Never close a tab or change a task on a selection click.
    func selectIfModified(_ id:ID,current:ID? = nil) -> Bool {
        let flags=NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
        guard !flags.intersection([.shift,.command]).isEmpty else {return false}
        click(id,current:current,flags:flags)
        return true
    }
    fileprivate func selectAll() {value.selectAll(in:order)}
    fileprivate func move(_ delta:Int,shift:Bool,jump:Bool) {
        guard !order.isEmpty else {return}
        let start = value.lead.flatMap { order.firstIndex(of:$0) } ?? 0
        let i = jump ? (delta < 0 ? 0 : order.count-1) : min(max(start+delta,0),order.count-1)
        value.choose(order[i],in:order,shift:shift)
    }
}

private struct ListKeyInput<ID:Hashable>:NSViewRepresentable {
    let model:ListChoice<ID>
    let order:[ID]
    let horizontal:Bool
    let action:(ListAction,[ID])->Bool
    func makeNSView(context:Context) -> ListKeys {
        let view = ListKeys()
        view.focusRingType = .none
        view.setAccessibilityElement(false)
        return view
    }
    func updateNSView(_ view:ListKeys,context:Context) {
        model.order = order
        model.keys = view
        #if OCTOMARK_QA
        view.observed = model
        #endif
        view.horizontal = horizontal
        view.clearOnBlur = model.clearOnBlur
        view.perform = { [weak model] command in
            guard let model else {return false}
            return action(command,model.selected)
        }
        view.all = { [weak model] in model?.selectAll() }
        view.step = { [weak model] in model?.move($0,shift:$1,jump:$2) }
        view.clear = { [weak model] in model?.clear() }
    }
    static func dismantleNSView(_ view:ListKeys,coordinator:()) {
        view.perform = {_ in false}
        view.clear = {}
    }
}

extension View {
    @ViewBuilder func listRowID(_ id:String) -> some View {
        #if OCTOMARK_QA
        accessibilityIdentifier(id).background {
            if ProcessInfo.processInfo.arguments.contains("--lists") || ProcessInfo.processInfo.arguments.contains("--tables") {
                TestRow(id:id).allowsHitTesting(false)
            }
        }
        #else
        accessibilityIdentifier(id)
        #endif
    }

    func listKeys<ID:Hashable>(_ model:ListChoice<ID>,order:[ID],horizontal:Bool = false,
                               action:@escaping (ListAction,[ID])->Bool) -> some View {
        background { ListKeyInput(model:model,order:order,horizontal:horizontal,action:action) }
            .onChange(of:order) { _,order in model.reconcile(order) }
    }
}
