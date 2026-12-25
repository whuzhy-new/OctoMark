import SwiftUI

/// The same file can appear in Recent, Starred, and multiple mounted folders.
/// Clicks address a row. Commands operate on unique files in display order.
struct SidebarRow:Hashable {
    enum Section:Hashable { case recent,stars,tree(String) }
    let section:Section
    let path:String
    var folder = false
    var url:URL { URL(fileURLWithPath:path,isDirectory:folder) }

    static func visible(roots:[FileNode],collapsed:Set<String>,recent:[String],stars:[String]) -> [Self] {
        var result = recent.map { Self(section:.recent,path:$0) }
        result += stars.map { Self(section:.stars,path:$0) }
        func append(_ parent:FileNode,section:Section) {
            guard !collapsed.contains(parent.id) else {return}
            for item in parent.children ?? [] {
                result.append(Self(section:section,path:item.id,folder:item.children != nil))
                if item.children != nil {append(item,section:section)}
            }
        }
        for root in roots {append(root,section:.tree(root.id))}
        return result
    }
}

extension ListChoice where ID == SidebarRow {
    func click(_ row:SidebarRow,active:URL?) -> Bool {
        let current=active.flatMap { url in
            let local=SidebarRow(section:row.section,path:url.path)
            return order.contains(local) ? local : order.first(where:{$0.path==url.path})
        }
        return click(row,current:current)
    }
}

struct FileTargets {
    let urls:[URL]
    var files:[URL] {urls.filter{!$0.hasDirectoryPath}}
    init(_ entries:[URL]) {
        var seen = Set<String>()
        urls = entries.filter {seen.insert($0.path).inserted}
    }
    @MainActor func allMarked(_ app:Workspace) -> Bool {
        let stars = Set(app.favorites)
        return files.allSatisfy {stars.contains($0.path)}
    }
    @MainActor func perform(_ action:ListAction,in app:Workspace) -> Bool {
        switch action {
        case .open:
            if !files.isEmpty { app.start(files) }
            else if !urls.isEmpty {
                let paths = Set(urls.map(\.path))
                if app.collapsed.isDisjoint(with:paths) {app.collapsed.formUnion(paths)}
                else {app.collapsed.subtract(paths)}
            }
        case .copy:
            if !urls.isEmpty { app.copy(urls.map(\.path).joined(separator:"\n"),message:"已复制 \(urls.count) 项路径") }
        case .star:
            guard !files.isEmpty else {return true}
            let paths = files.map(\.path)
            let set = Set(paths)
            if allMarked(app) { app.favorites.removeAll {set.contains($0)} }
            else {
                let existing = Set(app.favorites)
                app.favorites = paths.filter{!existing.contains($0)} + app.favorites
                app.showStars = true
            }
        default: return false
        }
        return true
    }
}

struct FileSelectionMenu:View {
    @ObservedObject var app:Workspace
    let targets:FileTargets
    var allowOpen = true
    var recent = false
    var body:some View {
        if allowOpen && !targets.files.isEmpty {
            Button("打开 \(targets.files.count) 篇文稿",systemImage:"doc.on.doc") {
                _ = targets.perform(.open,in:app)
            }
        }
        if targets.files.isEmpty {
            let expand = targets.urls.contains {app.collapsed.contains($0.path)}
            Button(expand ? "展开所选文件夹" : "收起所选文件夹") { _ = targets.perform(.open,in:app) }
        } else {
            let marked = targets.allMarked(app)
            Button(marked ? "取消所选文稿的星标" : "为所选文稿添加星标",systemImage:marked ? "star.slash":"star") {
                _ = targets.perform(.star,in:app)
            }
        }
        Divider()
        Button("复制 \(targets.urls.count) 项路径",systemImage:"doc.on.clipboard") { _ = targets.perform(.copy,in:app) }
        Button("在 Finder 中显示",systemImage:"folder") {NSWorkspace.shared.activateFileViewerSelecting(targets.urls)}
        if recent {
            Button("从最近打开中移除",systemImage:"minus.circle") {
                let paths = Set(targets.urls.map(\.path))
                app.recent.removeAll { paths.contains($0) }
                app.scheduleState()
            }
        }
    }
}

extension Workspace {
    var sidebarRows:[SidebarRow] {
        SidebarRow.visible(roots:roots,collapsed:collapsed,recent:showRecent ? Array(recent.prefix(8)):[],stars:showStars ? favorites:[])
    }
}
