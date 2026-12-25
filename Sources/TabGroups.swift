import SwiftUI

enum TabLanding: Equatable {
    case before, inside, after

    static func at(_ fraction:CGFloat, acceptsMember:Bool) -> Self {
        if acceptsMember && (0.2...0.8).contains(fraction) {return .inside}
        return fraction < 0.5 ? .before:.after
    }
}

extension Workspace {
    func group(of tab:UUID) -> TabGroup<UUID>? {
        tabGroups.first { $0.members.contains(tab) }
    }

    func restoreGroups(_ saved:[TabGroup<String>]) {
        var byPath=Dictionary(docs.map{($0.url.path,$0.id)},uniquingKeysWith:{first,_ in first})
        var seen=Set<UUID>()
        tabGroups=saved.compactMap { entry in
            guard seen.insert(entry.id).inserted else {return nil}
            let group=entry.mapped { byPath.removeValue(forKey:$0) }
            return group.members.isEmpty ? nil:group
        }
        // A missing file or a recovered draft must never split one group in two.
        let order=docs
        for group in tabGroups {
            let members=order.filter {group.members.contains($0.id)}
            guard let first=members.first, let index=docs.firstIndex(where:{$0 === first}) else {continue}
            docs.removeAll {group.members.contains($0.id)}
            docs.insert(contentsOf:members,at:index)
        }
        normalizeGroups()
    }

    private func normalizeGroups() {
        let order=docs.map(\.id)
        tabGroups = tabGroups.compactMap { group in
            var group=group
            let included=Set(group.members)
            group.members=order.filter {included.contains($0)}
            return group.members.isEmpty ? nil:group
        }.sorted { (order.firstIndex(of:$0.members[0]) ?? 0) < (order.firstIndex(of:$1.members[0]) ?? 0) }
        scheduleState()
    }

    func detachTab(_ tab:UUID) {
        guard let i=tabGroups.firstIndex(where:{$0.members.contains(tab)}) else {return}
        tabGroups[i].members.removeAll {$0==tab}
        if tabGroups[i].members.isEmpty {tabGroups.remove(at:i)}
    }

    func revealGroup(of tab:UUID) {
        guard let i=tabGroups.firstIndex(where:{$0.folded && $0.members.contains(tab)}) else {return}
        tabGroups[i].folded=false
        scheduleState()
    }
    func toggleGroup(_ id:UUID) {
        guard let i=tabGroups.firstIndex(where:{$0.id==id}) else {return}
        tabGroups[i].folded.toggle()
        scheduleState()
    }
    func dissolveGroup(_ id:UUID) {
        tabGroups.removeAll {$0.id==id}
        scheduleState()
    }
    func editGroup(_ id:UUID,name:String,tint:Int) {
        guard let i=tabGroups.firstIndex(where:{$0.id==id}) else {return}
        tabGroups[i].name=name
        tabGroups[i].tint=tint
        scheduleState()
    }

    @discardableResult
    func createGroup(for tab:UUID,name:String,tint:Int) -> UUID? {
        createGroup(for:[tab],name:name,tint:tint)
    }
    @discardableResult
    func createGroup(for tabs:[UUID],name:String,tint:Int) -> UUID? {
        let ids=Set(tabs)
        let batch=docs.filter {ids.contains($0.id)}
        guard let first=batch.first,batch.count==ids.count,
              var slot=docs.firstIndex(where:{$0 === first}) else {return nil}
        // Do not split an existing group around the new one.
        var rest=docs.filter {!ids.contains($0.id)}
        if let old=group(of:first.id),let last=rest.lastIndex(where:{old.members.contains($0.id)}) {
            slot=last+1
        }
        for id in ids {detachTab(id)}
        rest.insert(contentsOf:batch,at:slot)
        docs=rest
        let group=TabGroup(name:name,tint:tint,members:batch.map(\.id))
        tabGroups.append(group)
        normalizeGroups()
        return group.id
    }
    func removeFromGroup(_ tab:UUID) {
        removeFromGroups([tab])
    }
    func removeFromGroups(_ tabs:[UUID]) {
        let ids=Set(tabs)
        for group in tabGroups {
            let selection=group.members.filter(ids.contains)
            if let first=selection.first { placeTab(first,relativeTo:group.id,at:.after,selection:selection) }
        }
    }
    func closeTabs(_ ids:Set<UUID>) {
        // Flush each document through the same draft safeguards as a single
        // close. Close the current one last, so focus only moves once.
        let current=active
        for doc in docs where ids.contains(doc.id) && doc !== current {close(doc)}
        if let current,ids.contains(current.id) {close(current)}
    }

    // A drop changes ordering and membership together. Hovering, cancellation
    // and invalid targets never touch the workspace or the active document.
    @discardableResult
    func placeTab(_ source:UUID,relativeTo target:UUID,at edge:TabLanding,selection:[UUID] = []) -> Bool {
        guard source != target else {return false}
        let collection=tabGroups.first {$0.id==source}
        let moving=Set(collection?.members ?? (selection.contains(source) ? selection : [source]))
        let header=tabGroups.first {$0.id==target}
        let destination=header ?? group(of:target)
        guard !moving.contains(target),collection == nil || collection?.id != destination?.id else {return false}
        let batch=docs.filter {moving.contains($0.id)}
        guard batch.count==moving.count else {return false}
        let remaining=docs.filter {!moving.contains($0.id)}
        var anchor=target
        var originalSlot:Int?
        var membership:UUID?
        if let destination {
            if edge == .inside {
                guard collection == nil else {return false}
                membership=destination.id
            }
            if collection != nil || header != nil {
                let others=destination.members.filter {!moving.contains($0)}
                if others.isEmpty {
                    guard let first=destination.members.first else {return false}
                    let prefix=docs.prefix(while:{$0.id != first})
                    originalSlot=prefix.filter{!moving.contains($0.id)}.count
                } else {
                    anchor=edge == .before ? others.first! : others.last!
                }
            } else if edge != .inside {
                // Inserting between two members joins their group. The outer
                // edge of a group is also a drop target for leaving it.
                let members=destination.members.filter {!moving.contains($0)}
                if edge == .before ? members.first != target : members.last != target {
                    membership=destination.id
                }
                if moving.isSubset(of:destination.members) {membership=destination.id}
            }
        } else if edge == .inside {return false}
        guard let slot=originalSlot ?? remaining.firstIndex(where:{$0.id==anchor}).map({$0+(edge == .before ? 0:1)}) else {return false}
        if collection == nil {
            for id in moving where group(of:id)?.id != membership {detachTab(id)}
            if let membership,let i=tabGroups.firstIndex(where:{$0.id==membership}) {
                tabGroups[i].members.removeAll(where:moving.contains)
                tabGroups[i].members.append(contentsOf:batch.map(\.id))
                tabGroups[i].folded=false
            }
        }
        var result=remaining
        result.insert(contentsOf:batch,at:slot)
        docs=result
        normalizeGroups()
        return true
    }

    @discardableResult
    func moveTab(_ id:UUID,to target:UUID) -> Bool {
        guard let start=docs.firstIndex(where:{$0.id==id}),
              let end=docs.firstIndex(where:{$0.id==target}) else {return false}
        return id==target || placeTab(id,relativeTo:target,at:start<end ? .after:.before)
    }
}
