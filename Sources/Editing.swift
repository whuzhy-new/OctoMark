import Foundation

enum EditAction {
    case bold, italic, strike, code, highlight, list, ordered, task, quote, rule, codeBlock, math
    case heading(Int), insert(String), link(String,String), table(Int,Int)
}

struct TextEdit {
    var range: NSRange
    var value: String
    var selection: NSRange
    static func literal(_ value: String, range: NSRange) -> TextEdit {
        let value = TextSource.normalizedLines(value)
        return .init(range:range,value:value,selection:NSRange(location:range.location+value.utf16.count,length:0))
    }
    func applying(_ text: String) -> String { (text as NSString).replacingCharacters(in:range,with:value) }
}

enum MarkdownEdit {
    static func safe(_ selection: NSRange, in value: String) -> NSRange {
        let s = value as NSString
        if selection.location < 0 || selection.length < 0 {return .init(location:0,length:0)}
        if selection.location >= s.length { return NSRange(location:s.length,length:0) }
        let range = NSRange(location:selection.location,length:min(selection.length,s.length-selection.location))
        if range.length == 0 {
            let start = s.rangeOfComposedCharacterSequence(at:range.location).location
            return NSRange(location:start,length:0)
        }
        return s.rangeOfComposedCharacterSequences(for:range)
    }

    static func apply(_ action: EditAction, text: String, selection: NSRange, reading:Bool = false) -> TextEdit {
        let source = text as NSString
        let sel = safe(selection,in:text)
        let chosen = source.substring(with:sel)
        func wrapped(_ left: String,_ right: String,_ example: String) -> TextEdit {
            let a = left.utf16.count, b = right.utf16.count
            let isStrongOnly = left == "*" && chosen.hasPrefix("**") && chosen.hasSuffix("**") && !chosen.hasPrefix("***")
            if !isStrongOnly,chosen.hasPrefix(left), chosen.hasSuffix(right), chosen.utf16.count >= a+b {
                let whole = (chosen as NSString).substring(with:.init(location:a,length:sel.length-a-b))
                return .init(range:sel,value:whole,selection:.init(location:sel.location,length:whole.utf16.count))
            }
            let leadingStars = source.substring(to:sel.location).reversed().prefix(while:{$0=="*"}).count
            let trailingStars = source.substring(from:NSMaxRange(sel)).prefix(while:{$0=="*"}).count
            let italicOutside = left != "*" || min(leadingStars,trailingStars)%2 == 1
            if italicOutside,sel.location>=a && NSMaxRange(sel)+b<=source.length,
               source.substring(with:.init(location:sel.location-a,length:a)) == left,
               source.substring(with:.init(location:NSMaxRange(sel),length:b)) == right {
                let r = NSRange(location:sel.location-a,length:sel.length+a+b)
                return .init(range:r,value:chosen,selection:.init(location:r.location,length:sel.length))
            }
            let inside = sel.length == 0 ? example : chosen
            return .init(range:sel,value:left+inside+right,selection:.init(location:sel.location+a,length:inside.utf16.count))
        }
        func block(_ before: String, _ middle: String, _ after: String) -> TextEdit {
            let lead = sel.location > 0 && source.character(at:sel.location-1) != 10 ? "\n\n" : ""
            let end = NSMaxRange(sel)
            let trail = end < source.length && source.character(at:end) != 10 ? "\n\n" : "\n"
            let value = lead+before+middle+after+trail
            return .init(range:sel,value:value,selection:.init(location:sel.location+(lead+before).utf16.count,length:middle.utf16.count))
        }
        func prefix(_ pattern: String, _ target:(Int)->String, toggle: Bool = true, matches:String? = nil) -> TextEdit {
            var range = source.lineRange(for:sel)
            if range.length > 0 && source.character(at:NSMaxRange(range)-1) == 10 { range.length -= 1 }
            let lines = source.substring(with:range).components(separatedBy:"\n")
            let re = try! NSRegularExpression(pattern:pattern)
            let several = reading && lines.count>1
            let clear = toggle && lines.allSatisfy { line in
                let value = String(line.drop(while:{$0==" " || $0=="\t"}))
                if several && value.isEmpty {return true}
                if let matches {return value.range(of:matches,options:.regularExpression) != nil}
                return value.hasPrefix(target(0))
            }
            var index = 0
            let result = lines.map { line -> String in
                let space = line.prefix { $0 == " " || $0 == "\t" }
                let original = String(line.dropFirst(space.count))
                if several && original.isEmpty {return line}
                defer {index+=1}
                let content = re.stringByReplacingMatches(in:original,range:NSRange(location:0,length:original.utf16.count),withTemplate:"")
                return space+(clear ? "" : target(index))+content
            }.joined(separator:"\n")
            let count = result.utf16.count
            let shift = min(count,max(0,sel.location-range.location + count-range.length))
            if reading && lines.count == 1 {
                let end = min(count,max(shift,NSMaxRange(sel)-range.location+count-range.length))
                return .init(range:range,value:result,selection:.init(location:range.location+shift,length:end-shift))
            }
            return .init(range:range,value:result,selection:sel.length == 0 ? .init(location:range.location+shift,length:0) : .init(location:range.location,length:count))
        }
        let list = #"^(?:(?:[-+*]|\d+[.)])\s+)(?:\[[ xX]\]\s+)?"#
        switch action {
        case .bold: return wrapped("**","**","加粗文本")
        case .italic: return wrapped("*","*","斜体文本")
        case .strike: return wrapped("~~","~~","删除文本")
        case .code: return wrapped("`","`","code")
        case .highlight: return wrapped("==","==","高亮文本")
        case .list: return prefix(list,{_ in "- "},matches:#"^[-+*][ \t]+(?!\[[ xX]\])"#)
        case .ordered: return prefix(list,{i in "\(i+1). "},matches:#"^\d+[.)][ \t]+(?!\[[ xX]\])"#)
        case .task: return prefix(list,{_ in "- [ ] "},matches:#"^(?:[-+*]|\d+[.)])\s+\[[ xX]\](?:\s+|$)"#)
        case .quote: return prefix(#"^>\s?"#,{_ in "> "})
        case .heading(let n):
            // Older reading edits escaped each hash. Only consume that exact
            // prefix when the user explicitly chooses the matching heading.
            let pattern = reading && (1...6).contains(n) ? ##"^(?:#{1,6}|(?:\\#){\##(n)})\s+"## : #"^#{1,6}\s+"#
            return prefix(pattern,{ _ in n>0 ? String(repeating:"#",count:min(n,6))+" " : "" },toggle:n>0)
        case .codeBlock:
            let longest = chosen.components(separatedBy:"\n").map {
                $0.drop(while:{$0==" "}).prefix(while:{$0=="`"}).count
            }.max() ?? 0
            let fence = String(repeating:"`",count:max(3,longest+1))
            return block(fence+"\n",chosen.isEmpty && !reading ? "在这里输入代码" : chosen,"\n"+fence)
        case .math: return block("$$\n",chosen.isEmpty ? "E = mc^2" : chosen,"\n$$")
        case .rule: return block("---\n\n","","")
        case .insert(let value): return .literal(value,range:sel)
        case .link(let label,let href):
            let label = label.replacingOccurrences(of:"]",with:"\\]")
            let url = href.replacingOccurrences(of:" ",with:"%20").replacingOccurrences(of:"(",with:"%28").replacingOccurrences(of:")",with:"%29")
            return .literal("[\(label)](\(url))",range:sel)
        case .table(let rows,let cols):
            let cols = min(max(cols,1),12)
            let names = (1...cols).map { "列 \($0)" }
            let cell = "| "+Array(repeating:" ",count:cols).joined(separator:" | ")+" |"
            if reading {
                let divider = "| "+Array(repeating:"---",count:cols).joined(separator:" | ")+" |"
                let table = [cell,divider]+Array(repeating:cell,count:min(max(1,rows),50))
                return block("| ","",String(table.joined(separator:"\n").dropFirst(2)))
            }
            let header = "| "+names.joined(separator:" | ")+" |"
            let rule = "| "+Array(repeating:"---",count:cols).joined(separator:" | ")+" |"
            let table = [header,rule]+Array(repeating:cell,count:min(max(1,rows),50))
            return block("| ","列 1",String(table.joined(separator:"\n").dropFirst(5)))
        }
    }

    static func insideFence(_ text:NSString,before:Int) -> Bool {
        var blocks = MarkdownBlocks()
        for row in text.substring(to:before).split(separator:"\n",omittingEmptySubsequences:false) {_ = blocks.content(row)}
        let row = text.substring(with:text.lineRange(for:NSRange(location:before,length:0)))
        return blocks.content(row[...]) == nil
    }

    // Match the whole marker, never just the space before a task box.
    private static let itemStart = try! NSRegularExpression(pattern:#"^((?:[ \t]*>[ \t]?)*)([ \t]*)(?:[-+*]|[0-9]{1,9}[.)])[ \t]+(?:\[[ xX]\](?:[ \t]+|$))?"#)
    static func removeListMarker(text:String,selection:NSRange) -> TextEdit? {
        let source = text as NSString, at = selection.location
        guard selection.length==0, at>0, at<=source.length,
              [9,32,93].contains(source.character(at:at-1)) else {return nil}
        var start=0,end=0,bodyEnd=0
        source.getLineStart(&start,end:&end,contentsEnd:&bodyEnd,for:selection)
        let range = NSRange(location:start,length:bodyEnd-start)
        let row = source.substring(with:range)
        guard let match = itemStart.firstMatch(in:row,range:NSRange(location:0,length:range.length)),
              start+match.range.length==at, !insideFence(source,before:start) else {return nil}
        // Blank boundaries prevent lazy continuation into a previous item
        // and let a following ordered list start above 1.
        let quote = (row as NSString).substring(with:match.range(at:1))
        let indent = (row as NSString).substring(with:match.range(at:2))
        let blank = quote.trimmingCharacters(in:.whitespaces)
        var prefix = quote+indent
        if start>0 {
            let previous = source.lineRange(for:NSRange(location:start-1,length:0))
            let above = source.substring(with:previous).trimmingCharacters(in:.whitespacesAndNewlines)
            if !above.isEmpty && above != blank {prefix = blank+"\n"+prefix}
        }
        var replacement = prefix+source.substring(with:NSRange(location:at,length:bodyEnd-at))
        if end<source.length {
            let next = source.lineRange(for:NSRange(location:end,length:0))
            if itemStart.firstMatch(in:source.substring(with:next),range:NSRange(location:0,length:next.length)) != nil {
                replacement += "\n"+blank
            }
        }
        return TextEdit(range:range,value:replacement,selection:NSRange(location:start+prefix.utf16.count,length:0))
    }

    static let listPattern = try! NSRegularExpression(pattern:#"^([ \t]*)([-+*]|([0-9]{1,9})([.)])|>)[ \t]+(\[[ xX]\][ \t]+)?(.*)$"#)
    static func continuation(text: String, selection: NSRange) -> TextEdit? {
        let s = text as NSString
        guard selection.length == 0, selection.location <= s.length else { return nil }
        let from = s.lineRange(for:selection).location
        let prefix = NSRange(location:from,length:selection.location-from)
        // Markdown-looking lines within a fenced code sample are always literal.
        let line = s.substring(with:prefix) as NSString
        guard let m = listPattern.firstMatch(in:line as String,range:.init(location:0,length:line.length)) else { return nil }
        if insideFence(s,before:from) {return nil}
        func piece(_ n:Int)->String { m.range(at:n).location == NSNotFound ? "" : line.substring(with:m.range(at:n)) }
        if piece(6).trimmingCharacters(in:.whitespaces).isEmpty { return .literal("",range:prefix) }
        var marker = piece(2)
        if let n = Int(piece(3)), n < Int.max { marker = String(n+1)+piece(4) }
        return .literal("\n"+piece(1)+marker+" "+(piece(5).isEmpty ? "" : "[ ] "), range:selection)
    }

    static func toggle(_ text: String,line: Int,checked: Bool) -> TextEdit? {
        toggle(text,lines:[line],checked:checked)
    }

    // All replacements are one UTF-16 unit. Preserve the text between them
    // verbatim and return one edit, so one Undo restores the whole selection.
    static func toggle(_ text:String,lines:Set<Int>,checked:Bool) -> TextEdit? {
        let s=text as NSString,index=DocumentIndex.make(text)
        let selected=index.tasks.filter{lines.contains($0.line)}
        guard selected.count==lines.count else {return nil}
        var marks=[NSRange]()
        for task in selected where task.done != checked {
            let range=s.lineRange(for:NSRange(location:index.offset(at:task.line),length:0))
            guard let m=DocumentIndex.taskRegex.firstMatch(in:text,options:.withTransparentBounds,range:range) else {return nil}
            marks.append(m.range(at:1))
        }
        guard let first=marks.first,let last=marks.last else {return nil}
        let range=NSUnionRange(first,last)
        let value=NSMutableString(string:s.substring(with:range))
        for mark in marks {
            value.replaceCharacters(in:NSRange(location:mark.location-range.location,length:1),with:checked ? "x":" ")
        }
        return .literal(value as String,range:range)
    }

    static func matches(_ value: String,_ needle: String,exact: Bool) -> [NSRange] {
        guard !needle.isEmpty else { return [] }
        let text = value as NSString
        var found:[NSRange] = [], pos = 0
        while pos < text.length {
            let match = text.range(of:needle,options:exact ? [.literal] : [.caseInsensitive],range:.init(location:pos,length:text.length-pos))
            if match.location == NSNotFound || match.length == 0 { break }
            found.append(match)
            pos = NSMaxRange(match)
        }
        return found
    }
}
