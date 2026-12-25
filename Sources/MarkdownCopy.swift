import Foundation

/// Move only assets referenced by inline and reference images. Never scan or copy
/// the contents of unrelated folders. A managed copy is written beside the new file.
struct MarkdownCopy {
    struct Result {
        let count:Int
        let skipped:Int
        let text:String
    }
    private static let reference = try! NSRegularExpression(pattern:#"(?<!\\)!\[(?:\\.|[^\]\\\n])*\]\(\s*(?:<([^>\n]+)>|((?:\\.|[^\s()\\]|\([^\s()]*\))+))(?:\s+(?:\"(?:\\.|[^\"\\])*\"|'(?:\\.|[^'\\])*'|\([^)]*\)))?\s*\)"#)
    private static let refImage = try! NSRegularExpression(pattern:#"(?<!\\)!\[([^\]\n]*)\](?!\()(?:\[([^\]\n]*)\])?"#)
    private static let definition = try! NSRegularExpression(pattern:#"(?m)^[ \t]*\[([^\]\n]+)\]:\s*(?:<([^>\n]+)>|([^\s]+))(?:[ \t]+(?:\"[^\"\n]*\"|'[^'\n]*'|\([^)\n]*\)))?[ \t]*$"#)
    private static let ticks = try! NSRegularExpression(pattern:#"`+"#)

    // Match paired runs with the same length, including across soft line breaks.
    private static func codeSpans(_ text:String,in range:NSRange) -> [NSRange] {
        guard text.contains("`") else {return []}
        let marks = ticks.matches(in:text,range:range).map(\.range)
        var next = [Int:Int](), pairs = [Int:Int]()
        for i in marks.indices.reversed() {
            pairs[i] = next[marks[i].length]
            next[marks[i].length] = i
        }
        var spans = [NSRange](), i = 0
        while i < marks.count {
            if let end = pairs[i] {
                spans.append(NSUnionRange(marks[i],marks[end]))
                i = end+1
            } else {i += 1}
        }
        return spans
    }
    static func destinations(in markdown:String) -> [NSRange] {
        var blocks = MarkdownBlocks()
        var slots = [NSRange]()
        var labels = Set<String>()
        var targets = [String:NSRange]()
        var offset = 0, start = 0
        var paragraph = ""
        func key(_ value:String)->String {value.lowercased().split(whereSeparator:\.isWhitespace).joined(separator:" ")}
        func processParagraph() {
            defer {paragraph=""}
            guard paragraph.contains("[") else {return}
            let row = paragraph as NSString
            let full = NSRange(location:0,length:row.length)
            let code = codeSpans(paragraph,in:full)
            func ignored(_ match:NSTextCheckingResult) -> Bool {code.contains {NSLocationInRange(match.range.location,$0)}}
            func global(_ r:NSRange)->NSRange {.init(location:r.location+start,length:r.length)}
            for def in definition.matches(in:paragraph,range:full) where !ignored(def) {
                let name = key(row.substring(with:def.range(at:1)))
                let r = def.range(at:2).location == NSNotFound ? def.range(at:3):def.range(at:2)
                if targets[name]==nil {targets[name]=global(r)}
            }
            for match in reference.matches(in:paragraph,range:full) where !ignored(match) {
                slots.append(global(match.range(at:1).location != NSNotFound ? match.range(at:1):match.range(at:2)))
            }
            for match in refImage.matches(in:paragraph,range:full) where !ignored(match) {
                let r = match.range(at:2)
                let name = key(row.substring(with:r.location == NSNotFound || r.length==0 ? match.range(at:1):r))
                if !name.isEmpty {labels.insert(name)}
            }
        }
        for raw in markdown.split(separator:"\n",omittingEmptySubsequences:false) {
            defer {offset += raw.utf16.count + 1}
            guard let body = blocks.content(raw,paragraphContinuation:!paragraph.isEmpty),!body.isEmpty else {processParagraph();continue}
            if paragraph.isEmpty {start=offset}
            else {paragraph.append("\n")}
            // Preserve UTF-16 offsets for replacements, omitting only block syntax.
            paragraph += String(repeating:" ",count:raw.utf16.count-body.utf16.count)
            paragraph += body
        }
        processParagraph()
        let sorted = (slots+labels.compactMap{targets[$0]}).sorted{$0.location<$1.location}
        var end = 0
        return sorted.filter{range in
            guard range.location>=end else {return false}
            end = NSMaxRange(range)
            return true
        }
    }
    static let allowed:Set<String> = ["png","jpg","jpeg","gif","svg","avif","webp"]
    static func localImage(_ raw:String,in origin:URL) -> URL? {
        guard let path = raw.removingPercentEncoding?.replacingOccurrences(of:"\\(",with:"(").replacingOccurrences(of:"\\)",with:")"),
              !path.split(separator:"/").contains(where:{$0.hasPrefix(".") && $0 != "."}) else {return nil}
        let file = origin.appendingPathComponent(path).normalized
        guard file.isInside(origin), allowed.contains(file.pathExtension.lowercased()),
              let info = try? file.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey]),
              info.isRegularFile == true,let size = info.fileSize,size<32_000_000 else {return nil}
        return file
    }
    static func write(_ markdown:String,from url:URL,to destination:URL,withImages:Bool) throws -> Result {
        let fm = FileManager.default, origin = url.deletingLastPathComponent().normalized
        let output = destination.deletingLastPathComponent().normalized
        let assets = output.appendingPathComponent("assets",isDirectory:true)
        var created = [URL]()
        var createdFolder = false, committed = false
        var updated = markdown
        var skipped = 0
        defer {
            if !committed {
                for url in created { try? fm.removeItem(at:url) }
                if createdFolder,(try? fm.contentsOfDirectory(atPath:assets.path).isEmpty) == true {try? fm.removeItem(at:assets)}
            }
        }
        if withImages && origin.path != output.path {
            let source = markdown as NSString
            var edits = [(NSRange,String)](),files = [URL:String]()
            for slot in destinations(in:markdown) {
                let raw = source.substring(with:slot)
                guard !raw.hasPrefix("/"),!raw.hasPrefix("#"),URL(string:raw)?.scheme == nil else {continue}
                guard let file = localImage(raw,in:origin) else {skipped += 1;continue}
                if let link = files[file] { edits.append((slot,link));continue }
                guard assets.isInside(output), (try? assets.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink) != true else {
                    throw FileFailure("目标 assets 不可用。换一个目录，或取消复制图片。")
                }
                if !fm.fileExists(atPath:assets.path) {
                    try fm.createDirectory(at:assets,withIntermediateDirectories:false)
                    createdFolder = true
                }
                var target = assets.appendingPathComponent(file.lastPathComponent)
                if fm.fileExists(atPath:target.path) &&
                    (!target.isInside(assets) || !fm.contentsEqual(atPath:file.path,andPath:target.path)) {
                    target = Library.unique(file.stem,in:assets,extension:file.pathExtension)
                }
                if !fm.fileExists(atPath:target.path) {
                    try fm.copyItem(at:file,to:target)
                    created.append(target)
                }
                let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn:"-_.~"))
                let name = target.lastPathComponent.addingPercentEncoding(withAllowedCharacters:safe) ?? target.lastPathComponent
                let link = "assets/"+name
                files[file] = link
                edits.append((slot,link))
            }
            let value = NSMutableString(string:markdown)
            for (range,link) in edits.reversed() {value.replaceCharacters(in:range,with:link)}
            updated = value as String
        }
        try TextSource.Format().bytes(updated).write(to:destination,options:.atomic)
        committed = true
        return Result(count:created.count,skipped:skipped,text:updated)
    }
}
