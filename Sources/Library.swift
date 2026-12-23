import Foundation

struct FileNode: Hashable, Identifiable {
    let url: URL
    var children: [FileNode]?
    var id: String { url.path }
    var title: String { children == nil ? url.stem : url.lastPathComponent }
    var files: [URL] { children?.flatMap(\.files) ?? [url] }

    static func catalog(_ folder: URL, depth: Int = 0, errors: inout [String]) -> FileNode {
        var nodes = [FileNode]()
        do {
            let keys: Set<URLResourceKey> = [.isDirectoryKey,.isSymbolicLinkKey,.isRegularFileKey,.isPackageKey]
            for url in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles,.skipsPackageDescendants]) {
                guard let info = try? url.resourceValues(forKeys: keys), info.isSymbolicLink != true else { continue }
                if info.isDirectory == true {
                    if ["node_modules","target","Pods","vendor","DerivedData"].contains(url.lastPathComponent) || info.isPackage == true { continue }
                    if depth >= 18 { errors.append(url.path); continue }
                    let child = catalog(url, depth: depth+1, errors: &errors)
                    if child.children?.isEmpty == false || (url.lastPathComponent != "assets" && (depth == 0 || (try? FileManager.default.contentsOfDirectory(atPath:url.path).isEmpty) == true)) {nodes.append(child)}
                } else if info.isRegularFile == true && url.isTextFile {
                    nodes.append(FileNode(url: url))
                }
            }
        } catch { errors.append(folder.path) }
        nodes.sort {
            if ($0.children == nil) != ($1.children == nil) { return $0.children != nil }
            let order = ["入门指南","欢迎使用 OctoMark","Markdown 速查","公式与图表","快捷键","示例文稿"]
            let a = order.firstIndex(of: $0.title) ?? order.count
            let b = order.firstIndex(of: $1.title) ?? order.count
            return a == b ? $0.title.localizedStandardCompare($1.title) == .orderedAscending : a < b
        }
        return FileNode(url: folder, children: nodes)
    }
}

struct Recovery: Codable {
    var path: String
    var text: String
    var date: Date
    var baseline: Data
    var format: TextSource.Format
}

struct Version: Identifiable {
    let url: URL
    let date: Date
    var id: String { url.path }
}

struct SearchHit: Identifiable, Hashable {
    var url: URL
    var line: Int
    var detail: String
    var id: String { url.path + "#\(line)" }
}

struct Library {
    let root: URL
    let files: URL
    let versions: URL
    let drafts: URL
    private let fm = FileManager.default
    init(root: URL) {
        self.root = root.normalized
        files = self.root.appendingPathComponent("文稿", isDirectory: true)
        versions = self.root.appendingPathComponent("版本", isDirectory: true)
        drafts = self.root.appendingPathComponent("草稿", isDirectory: true)
    }

    static var main: Library {
        #if OCTOMARK_QA
        if let path = ProcessInfo.processInfo.environment["OCTOMARK_TEST_HOME"] {
            return .init(root: URL(fileURLWithPath: path))
        }
        return .init(root: FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("OctoMark-QA",isDirectory:true))
        #else
        return .init(root: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("OctoMark", isDirectory: true))
        #endif
    }

    var welcome: URL { files.appendingPathComponent("入门指南/欢迎使用 OctoMark.md") }
    var settings: URL { root.appendingPathComponent("workspace.json") }

    func prepare(samples: URL?) throws {
        for folder in [root,files,drafts,versions] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions:0o700])
        }
        let marker = root.appendingPathComponent(".initialized")
        guard !fm.fileExists(atPath: marker.path), let samples else { return }
        for url in try fm.contentsOfDirectory(at: samples, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) {
            let dest = files.appendingPathComponent(url.lastPathComponent)
            if !fm.fileExists(atPath: dest.path) { try fm.copyItem(at: url, to: dest) }
        }
        try Data().write(to: marker, options: .atomic)
    }
    func readShelf() throws -> Shelf {
        guard fm.fileExists(atPath: settings.path) else { return Shelf() }
        return try JSONDecoder().decode(Shelf.self, from: Data(contentsOf: settings))
    }
    func writeShelf(_ value: Shelf) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
        try enc.encode(value).write(to: settings, options: .atomic)
    }
    // A stable filename for a path. The recovery record itself always carries the full path.
    private func key(_ url: URL) -> String {
        var value: UInt64 = 14695981039346656037
        for unit in url.path.precomposedStringWithCanonicalMapping.utf8 { value = (value ^ UInt64(unit)) &* 1099511628211 }
        return String(value, radix: 16)
    }
    func draftURL(for url: URL) -> URL { drafts.appendingPathComponent(key(url) + ".json") }
    func hasDraft(_ url:URL) -> Bool { fm.fileExists(atPath:draftURL(for:url).path) }
    func readDraft(_ url: URL) -> Recovery? {
        guard let data = try? Data(contentsOf: draftURL(for: url)),
              let record = try? JSONDecoder().decode(Recovery.self, from: data), record.path == url.path else { return nil }
        return record
    }
    func saveDraft(_ draft: Recovery, exclusive:Bool = false) throws {
        let url = URL(fileURLWithPath: draft.path)
        if hasDraft(url) && readDraft(url)==nil {throw FileFailure("原草稿无法确认，已保留文件，请另存文稿。")}
        try JSONEncoder().encode(draft).write(to:draftURL(for:url),options:exclusive ? .withoutOverwriting:.atomic)
    }
    func clearDraft(_ url: URL) {
        if readDraft(url) != nil { try? fm.removeItem(at: draftURL(for: url)) }
    }
    func draftPaths() -> [String] {
        let urls = (try? fm.contentsOfDirectory(at: drafts, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "json" }.compactMap {
            guard let data = try? Data(contentsOf: $0) else { return nil }
            return (try? JSONDecoder().decode(Recovery.self, from: data))?.path
        }
    }
    func history(_ url: URL) -> [Version] {
        let folder = versions.appendingPathComponent(key(url))
        let urls = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return urls.filter(\.isTextFile).map {
            Version(url:$0,date:(try? $0.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
        }.sorted { $0.date > $1.date }
    }
    func archive(_ data: Data, for url: URL, force: Bool) throws {
        let list = history(url)
        if !force, let recent = list.first, -recent.date.timeIntervalSinceNow < 60 { return }
        if let newest = list.first, (try? Data(contentsOf: newest.url)) == data { return }
        let folder = versions.appendingPathComponent(key(url))
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent(UUID().uuidString + ".md"), options: .withoutOverwriting)
        for expired in list.dropFirst(39) { try? fm.removeItem(at: expired.url) }
    }
    func moveHistory(from url: URL, to new: URL) {
        let old = versions.appendingPathComponent(key(url))
        let dest = versions.appendingPathComponent(key(new))
        if fm.fileExists(atPath: old.path) && !fm.fileExists(atPath: dest.path) { try? fm.moveItem(at: old, to: dest) }
    }
    enum SaveResult { case ok(Data), changed, missing }
    func save(_ value: String, to url: URL, format: TextSource.Format, baseline: Data, manual: Bool) throws -> SaveResult {
        guard fm.fileExists(atPath: url.path) else { return .missing }
        let bytes = try format.bytes(value)
        let current = try TextSource.read(url)
        if bytes == current { return .ok(bytes) }
        guard current == baseline else { return .changed }
        guard fm.isWritableFile(atPath: url.path) else { throw FileFailure("当前文件为只读，请另存为新文稿。") }
        try archive(current, for: url, force: manual)
        // Recheck after the potentially slower history operation.
        guard try TextSource.read(url) == current else { return .changed }
        try bytes.write(to: url, options: .atomic)
        return .ok(bytes)
    }
    static func unique(_ name: String, in folder: URL, extension ext: String = "md", reserved:(URL)->Bool = {_ in false}) -> URL {
        var number = 1
        while true {
            let name = name + (number == 1 ? "" : " \(number)") + (ext.isEmpty ? "" : "."+ext)
            let next = folder.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: next.path) && !reserved(next) { return next }
            number += 1
        }
    }
    static func matches(_ query: String, files: [URL], buffers: [String:String], cancelled: () -> Bool) -> [SearchHit] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var names: [SearchHit] = [], hits: [SearchHit] = []
        var seen: Set<String> = []
        for url in files where seen.insert(url.path).inserted {
            if cancelled() { return [] }
            if term.isEmpty || url.stem.localizedStandardContains(term) {
                names.append(.init(url:url, line:-1, detail:url.deletingLastPathComponent().lastPathComponent))
            }
            if term.isEmpty || hits.count >= 120 { continue }
            let value = buffers[url.path] ?? (try? TextSource.load(TextSource.read(url)).text) ?? ""
            var count = 0
            for (i,line) in value.split(separator:"\n",omittingEmptySubsequences:false).enumerated() {
                if cancelled() || count >= 4 { break }
                guard let r = line.range(of:term,options:[.caseInsensitive,.diacriticInsensitive]) else { continue }
                let a = line.index(r.lowerBound,offsetBy:-26,limitedBy:line.startIndex) ?? line.startIndex
                let snippet = (a == line.startIndex ? "" : "…") + line[a...].prefix(88)
                hits.append(.init(url:url,line:i,detail:String(snippet)))
                count += 1
            }
        }
        return Array((names+hits).prefix(150))
    }
}
