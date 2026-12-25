import Foundation

/// IDs stay stable as rows move. Only the visible order determines a range.
struct RowSelection<ID:Hashable>:Equatable {
    private(set) var members = Set<ID>()
    private(set) var anchor:ID?
    private(set) var lead:ID?
    var engaged:Bool {lead != nil}

    mutating func choose(_ id:ID, in order:[ID], current:ID? = nil, command:Bool = false, shift:Bool = false) {
        guard let end = order.firstIndex(of:id) else {return}
        if !engaged, let current, order.contains(current), command || shift {
            members = [current]
            anchor = current
        }
        if shift {
            let start = anchor.flatMap { order.firstIndex(of:$0) } ?? end
            anchor = order[start]
            let span = order[min(start,end)...max(start,end)]
            if command {members.formUnion(span)}
            else {members = Set(span)}
        } else if command {
            if members.remove(id) == nil {
                members.insert(id)
                anchor = id
            } else if anchor == id {
                anchor = order[..<end].last(where:members.contains) ?? order[end...].first(where:members.contains)
            }
        } else {
            members = [id]
            anchor = id
        }
        lead = id
    }

    mutating func selectAll(in order:[ID]) {
        members = Set(order)
        anchor = order.first
        lead = order.last
    }

    mutating func reconcile(_ order:[ID]) {
        guard engaged else {return}
        members.formIntersection(order)
        if let anchor, !members.contains(anchor) {self.anchor = order.first(where:members.contains)}
        if let lead, !order.contains(lead) {self.lead = anchor}
        if lead == nil {self = .init()}
    }

    func ordered(in order:[ID]) -> [ID] { order.filter(members.contains) }
}
