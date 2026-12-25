import Foundation

enum DisplayMode: String, CaseIterable, Codable, Identifiable {
    case edit, split, read
    var id: Self { self }
    var title: String { switch self { case .edit: "编辑"; case .split: "分屏"; case .read: "阅读" } }
    var icon: String { switch self { case .edit: "square.and.pencil"; case .split: "rectangle.split.2x1"; case .read: "book" } }
}

enum Paper: String, CaseIterable, Codable, Identifiable {
    case auto, light, warm, dark
    var id: Self { self }
    var title: String { switch self { case .auto: "跟随系统"; case .light: "白纸"; case .warm: "暖纸"; case .dark: "夜读" } }
    var symbol: String { switch self { case .auto: "circle.lefthalf.filled"; case .light: "sun.max"; case .warm: "book.pages"; case .dark: "moon.stars" } }
}

enum Typeface: String, CaseIterable, Codable, Identifiable {
    case system, serif, mono
    var id: Self { self }
    var title: String { switch self { case .system: "系统"; case .serif: "宋体"; case .mono: "等宽" } }
}

struct ReadingPosition: Codable, Equatable {
    var line: Int = 0
    var fraction: Double = 0
    var progress: Double = 0
    var caret: Int = 0
}

struct Preferences: Codable, Equatable {
    // Optional so shelves written before the style gallery still decode.
    var renderStyleID: String?
    var paper = Paper.auto
    var typeface = Typeface.system
    // Keep the existing three font identifiers readable by older releases.
    private(set) var forceSystemFont: Bool?
    var readingTypeface: Typeface? {
        get { typeface == .system && forceSystemFont != true ? nil : typeface }
        set {
            typeface = newValue ?? .system
            forceSystemFont = newValue == .system ? true : nil
        }
    }
    var fontSize = 17.0
    var measure = 760.0
    var leading = 1.85
    var autoSave = true
    var syncScroll = true
    var openMode = DisplayMode.read
    var softBreaks = false
    var allowRemoteImages = false
    var highlightSource = true
    var useMonoSource = false
    var paragraphFocus = false
    var restore = true
    var smartLists = true
    var showStatus = true
}

// Store paths on disk, but use stable document identities for open tabs.
struct TabGroup<Member:Codable & Equatable>: Codable, Identifiable, Equatable {
    var id = UUID()
    var name:String
    var tint:Int
    var folded = false
    var members:[Member]

    func mapped<T>(_ transform:(Member)->T?) -> TabGroup<T> {
        TabGroup<T>(id:id,name:name,tint:tint,folded:folded,members:members.compactMap(transform))
    }
}

struct Shelf: Codable {
    var tabGroups:[TabGroup<String>]?
    var tabs: [String] = []
    var active: String?
    var modes: [String: DisplayMode] = [:]
    var positions: [String: ReadingPosition] = [:]
    var stars: [String] = []
    var recent: [String] = []
    var folders: [String] = []
    var collapsed: Set<String> = []
    var outline = true
    var sidebar = true
    var preferences = Preferences()
    mutating func changePath(_ old: String, to new: String?) {
        func changed(_ paths: [String]) -> [String] { paths.compactMap { $0 == old ? new : $0 } }
        tabs = changed(tabs)
        tabGroups = tabGroups?.compactMap { entry in
            var entry=entry
            entry.members = changed(entry.members)
            return entry.members.isEmpty ? nil:entry
        }
        stars = changed(stars)
        recent = changed(recent)
        if active == old { active = new }
        let position = positions.removeValue(forKey: old)
        let mode = modes.removeValue(forKey: old)
        if let new { positions[new] = position; modes[new] = mode }
    }
}

struct FileFailure: LocalizedError {
    let errorDescription: String?
    init(_ detail: String) { errorDescription = detail }
}

struct TextSource {
    var text: String
    var format: Format
    struct Format: Codable, Equatable {
        var encoding: UInt = String.Encoding.utf8.rawValue
        var bom: [UInt8] = []
        var newline = "\n"
        var name: String {
            switch String.Encoding(rawValue: encoding) {
            case .utf16LittleEndian: return "UTF-16 LE"
            case .utf16BigEndian: return "UTF-16 BE"
            default: return bom.isEmpty ? "UTF-8" : "UTF-8 BOM"
            }
        }
        func bytes(_ input: String) throws -> Data {
            let value = TextSource.normalizedLines(input)
            guard !value.utf8.contains(0) else {throw FileFailure("文稿含空字符，移除空字符后再保存。")}
            let raw = newline == "\n" ? value : value.replacingOccurrences(of: "\n", with: newline)
            guard let data = raw.data(using: String.Encoding(rawValue: encoding)) else {
                throw FileFailure("当前编码无法保存这些字符，请另存为 UTF-8。")
            }
            guard data.count+bom.count<=TextSource.byteLimit else {throw FileFailure("保存后会超过 24 MB，请拆分文稿。")}
            return Data(bom) + data
        }
    }
    static func normalizedLines(_ text:String) -> String {
        guard text.utf8.contains(13) else {return text}
        return text.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
    }
    static let byteLimit = 24 * 1024 * 1024
    static let extensions = ["md", "markdown", "mdown", "mkd", "mkdn", "mdx", "txt"]
    static let signatures: [([UInt8], String.Encoding)] = [
        ([0xef,0xbb,0xbf], .utf8), ([0xff,0xfe], .utf16LittleEndian), ([0xfe,0xff], .utf16BigEndian)
    ]
    static func load(_ data: Data) throws -> TextSource {
        let (bom, encoding) = signatures.first { data.starts(with: $0.0) } ?? ([], .utf8)
        guard data.count<=byteLimit else { throw FileFailure("单篇文稿超过 24 MB，请拆分文稿。") }
        if (encoding == .utf16LittleEndian || encoding == .utf16BigEndian) && (data.count - bom.count)%2 != 0 {
            throw FileFailure("UTF-16 文件末尾不完整。请先修复文件再打开。")
        }
        guard let src = String(data: data.dropFirst(bom.count), encoding: encoding), !src.utf8.contains(0) else {
            throw FileFailure("无法按 UTF-8 或带字节序标记的 UTF-16 读取这个文件。请先将它转换为纯文本。")
        }
        let newline = src.contains("\r\n") ? "\r\n" : (src.contains("\r") ? "\r" : "\n")
        let text = normalizedLines(src)
        return TextSource(text: text, format: Format(encoding: encoding.rawValue, bom: bom, newline: newline))
    }
    static func read(_ url: URL) throws -> Data {
        let fresh = URL(fileURLWithPath:url.path)
        let attr = try fresh.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard attr.isRegularFile == true else { throw FileFailure("请选择 Markdown 或纯文本文件。") }
        guard (attr.fileSize ?? 0) <= byteLimit else { throw FileFailure("单篇文稿超过 24 MB，请拆成几篇后再打开。") }
        let bytes = try Data(contentsOf:fresh,options:.uncached)
        guard bytes.count<=byteLimit else {throw FileFailure("单篇文稿超过 24 MB，请拆分文稿。")}
        return bytes
    }
}

struct Heading: Identifiable, Equatable {
    let level: Int
    let title: String
    let line: Int
    var id: Int { line }
}

/// Track literal blocks independently from inline text. Shared by outline,
/// checklist mutations, continuation and portable Markdown export.
struct MarkdownBlocks {
    private var fence:(marker:Character,length:Int,depth:Int)?
    private var listBase:Int?
    private var previousDepth = 0
    private static let list = try! NSRegularExpression(pattern:#"^(?:[-+*]|[0-9]{1,9}[.)])[ \t]+"#)

    mutating func content(_ raw:Substring,paragraphContinuation:Bool = false) -> Substring? {
        var line = raw
        var depth = 0
        while true {
            let trimmed = line.drop(while:{$0==" "})
            guard line.prefix(4).prefix(while:{$0==" "}).count<=3,trimmed.first==">" else {break}
            line = trimmed.dropFirst()
            if line.first==" " || line.first=="\t" {line = line.dropFirst()}
            depth += 1
        }
        if depth != previousDepth {listBase=nil;previousDepth=depth}
        if let f = fence, f.depth != depth {fence = nil}
        let prefix = line.prefix(while:{$0==" " || $0=="\t"})
        let indent = prefix.reduce(0){$1 == "\t" ? $0 + 4 - ($0 % 4) : $0+1}
        let body = line.dropFirst(prefix.count)
        if let f = fence {
            if f.marker == "$" {
                if body.trimmingCharacters(in:.whitespaces).hasSuffix("$$") {fence=nil}
                return nil
            }
            let marks = body.prefix(while:{$0 == f.marker}).count
            if indent<=3+(listBase ?? 0),marks>=f.length && body.dropFirst(marks).allSatisfy(\.isWhitespace) { fence=nil }
            return nil
        }
        if body.isEmpty {return body}
        if indent < (listBase ?? 0) {listBase=nil}
        if indent>=4+(listBase ?? 0) {return paragraphContinuation ? body:nil}
        var start = body
        if let first = body.first,first=="-" || first=="*" || first=="+" || first.isNumber {
            let s = String(body.prefix(24))
            if let match = Self.list.firstMatch(in:s,range:.init(location:0,length:s.utf16.count)) {
                listBase=indent+match.range.length
                start = body.dropFirst(match.range.length)
            }
        }
        if start.hasPrefix("$$") {
            if start.count<4 || !start.trimmingCharacters(in:.whitespaces).hasSuffix("$$") {
                fence = ("$",2,depth)
            }
            return nil
        }
        if let leading = start.first, leading=="`" || leading=="~" {
            let length = start.prefix(while:{$0==leading}).count
            if length>=3 && (leading != "`" || !start.dropFirst(length).contains("`")) {
                fence = (leading,length,depth)
                return nil
            }
        }
        return body
    }
}

struct OutlineEntry: Identifiable {
    let id:String
    let heading:Heading
    let parents:[String]
    let hasChildren:Bool

    static func make(_ headings:[Heading]) -> [OutlineEntry] {
        var path:[OutlineEntry]=[]
        var counts:[String:Int]=[:]
        return headings.enumerated().map { i,h in
            while let last=path.last,last.heading.level>=h.level {path.removeLast()}
            // Relative identities survive edits above a section. Distinguish
            // repeated headings and allow skipped Markdown heading levels.
            let key=(path.last?.id ?? "")+"/\(h.level):\(h.title.utf8.count):"+h.title
            counts[key,default:0]+=1
            let entry=OutlineEntry(id:key+"@\(counts[key]!)",heading:h,parents:path.map(\.id),
                hasChildren:i+1<headings.count && headings[i+1].level>h.level)
            path.append(entry)
            return entry
        }
    }
}

struct DocumentIndex {
    var headings: [Heading] = []
    var outline:[OutlineEntry]=[]

    func visibleOutline(folded:Set<String>) -> [OutlineEntry] {
        if folded.isEmpty {return outline}
        return outline.filter { !$0.parents.contains(where:folded.contains) }
    }
    func section(_ id:String,in text:String) -> String? {
        sections([id],in:text)
    }
    func sections(_ ids:Set<String>,in text:String) -> String? {
        guard !ids.isEmpty else {return nil}
        let source=text as NSString
        var ranges=[NSRange](),found=0
        for (i,entry) in outline.enumerated() where ids.contains(entry.id) {
            found += 1
            // A parent section already contains its entire subtree.
            guard !entry.parents.contains(where:ids.contains) else {continue}
            let from=offset(at:entry.heading.line)
            let next=headings.dropFirst(i+1).first(where:{$0.level<=entry.heading.level})
            let to=next.map{offset(at:$0.line)} ?? source.length
            guard to>=from,to<=source.length else {return nil}
            let range=NSRange(location:from,length:to-from)
            if let last=ranges.last,NSMaxRange(last)==from {
                ranges[ranges.count-1]=NSUnionRange(last,range)
            } else {ranges.append(range)}
        }
        guard found==ids.count else {return nil}
        return ranges.map{source.substring(with:$0)}.joined(separator:"\n")
    }
    func taskSource(_ lines:Set<Int>,in text:String) -> String? {
        let source=text as NSString
        let selected=tasks.filter{lines.contains($0.line)}
        guard !selected.isEmpty,selected.count==lines.count else {return nil}
        return selected.map { task in
            let range=source.lineRange(for:NSRange(location:offset(at:task.line),length:0))
            return source.substring(with:range).trimmingCharacters(in:.newlines)
        }.joined(separator:"\n")
    }
    var words = 0
    var chars = 0
    var minutes = 0
    struct TaskItem: Identifiable { var line:Int; var done:Bool; var name:String; var id:Int { line } }
    var tasks:[TaskItem] = []
    var taskTotal = 0
    var taskDone = 0
    var lineStarts: [Int] = [0]

    func line(at position: Int) -> Int {
        var lower = 0, upper = lineStarts.count
        while lower + 1 < upper {
            let mid = (lower + upper) / 2
            if lineStarts[mid] <= position { lower = mid } else { upper = mid }
        }
        return lower
    }
    func offset(at line: Int) -> Int { lineStarts[max(0, min(line, lineStarts.count - 1))] }

    static func make(_ text: String) -> Self {
        var index = Self()
        var blocks = MarkdownBlocks()
        var previous = ""
        var start = 0
        var inWord = false
        var cjk = 0
        let text = TextSource.normalizedLines(text)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        for (number, raw) in lines.enumerated() {
            if number > 0 { index.lineStarts.append(start) }
            start += raw.utf16.count + 1
            guard let trimmed = blocks.content(raw) else {previous="";continue}
            let s = String(trimmed).trimmingCharacters(in: .whitespaces)
            if raw.prefix(while: { $0 == " " }).count < 4 {
                let depth = s.prefix(while: { $0 == "#" }).count
                if (1...6).contains(depth), s.dropFirst(depth).first?.isWhitespace == true {
                    var label = String(s.dropFirst(depth)).trimmingCharacters(in: .whitespaces)
                    label = label.replacingOccurrences(of: #"\s+#+$"#, with: "", options: .regularExpression)
                    index.headings.append(.init(level: depth, title: normalizedTitle(label), line: number))
                    previous = ""
                } else if !previous.isEmpty, !s.isEmpty, s.allSatisfy({ $0 == "=" }) || s.allSatisfy({ $0 == "-" }) {
                    index.headings.append(.init(level: s.first == "=" ? 1 : 2, title: normalizedTitle(previous), line: number-1))
                    previous = ""
                    continue
                } else { previous = s }
            }
            if let match = taskRegex.firstMatch(in: s, range: NSRange(location: 0, length: s.utf16.count)) {
                index.taskTotal += 1
                let done = (s as NSString).substring(with: match.range(at: 1)).lowercased() == "x"
                if done { index.taskDone += 1 }
                index.tasks.append(.init(line:number,done:done,name:normalizedTitle((s as NSString).substring(from:NSMaxRange(match.range))).trimmingCharacters(in:.whitespaces)))
            }
            // Count each CJK ideograph and each run of Latin letters or digits as one reading unit.
            if s.hasPrefix("![") { continue }
            let plain = (s.contains("](") || s.contains("http")) ? s.replacingOccurrences(of: #"\]\([^)]+\)|https?://\S+"#, with: "", options: .regularExpression) : s
            inWord = false
            for scalar in plain.unicodeScalars {
                let u = scalar.value
                if (0x3400...0x9fff).contains(u) || (0x3040...0x30ff).contains(u) || (0x20000...0x323af).contains(u) || (0xac00...0xd7a3).contains(u) {
                    cjk += 1; inWord = false
                } else if scalar.properties.isAlphabetic || scalar.properties.numericType != nil {
                    if !inWord { index.words += 1 }
                    inWord = true
                } else if u != 39 && u != 0x2019 { inWord = false }
            }
        }
        index.outline = OutlineEntry.make(index.headings)
        index.chars = text.count
        index.minutes = Int(ceil(Double(cjk) / 400 + Double(index.words) / 220))
        index.words += cjk
        return index
    }

    static let taskRegex = try! NSRegularExpression(pattern: #"^[ \t]*(?:>[ \t]*)*(?:[-+*]|[0-9]{1,9}[.)])[ \t]+\[([ xX])\](?=\s|$)"#)
    static func normalizedTitle(_ value: String) -> String {
        value.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"(\*\*|__|~~|`|==)"#, with: "", options: .regularExpression)
    }
}

extension URL {
    var stem: String { deletingPathExtension().lastPathComponent }
    var normalized: URL { standardizedFileURL.resolvingSymlinksInPath() }
    var isTextFile: Bool { TextSource.extensions.contains(pathExtension.lowercased()) }
    func isInside(_ root: URL) -> Bool {
        normalized.path.hasPrefix(root.normalized.path + "/")
    }
    var displayPath: String {
        (path as NSString).abbreviatingWithTildeInPath
    }
}
