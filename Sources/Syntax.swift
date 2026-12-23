import SwiftUI
import AppKit

@MainActor
enum MarkdownStyle {
    typealias A = [NSAttributedString.Key: Any]
    private static func re(_ p:String) -> NSRegularExpression { try! NSRegularExpression(pattern:p,options:[.anchorsMatchLines]) }
    private static let heading = re(#"^( {0,3}#{1,6})[ \t]+(.+)$"#)
    private static let rule = re(#"^[ \t]*(?:---+|\*\*\*+|___+)\s*$"#)
    private static let bold = re(#"(\*\*|__)(?=\S)([^\n]+?)\1"#)
    private static let italic = re(#"(?<!\*)\*(?!\*)([^\n*]+)\*(?!\*)|(?<![\w_])_([^_\n]+)_(?!\w)"#)
    private static let link = re(#"!?\[([^\n\]]*)\]\(([^\n)]*)\)|\[\[([^\n\]]+)\]\]"#)
    private static let strike = re(#"~~[^\n]+?~~"#)
    private static let inlineCode = re(#"`[^`\n]+`|\$[^\n$]+\$"#)
    private static let block = re(#"^ {0,3}(`{3,}|~{3,})[^\n]*(?:\n[\s\S]*?^ {0,3}\1[ \t]*$|[\s\S]*\z)"#)
    private static let lists = re(#"^[ \t]*(?:[-+*]|\d+[.)])(?:[ \t]+\[[ xX]\])?(?=[ \t]+)"#)
    private static let quote = re(#"^[ \t]*>.*$"#)
    private static let highlight = re(#"==[^=\n]+=="#)

    static func font(for prefs: Preferences, size: CGFloat? = nil, weight:NSFont.Weight = .regular) -> NSFont {
        let size: CGFloat = size ?? CGFloat(prefs.fontSize)
        if prefs.useMonoSource || prefs.typeface == .mono {
            return .monospacedSystemFont(ofSize:size,weight:weight)
        }
        let base = NSFont.systemFont(ofSize:size,weight:weight)
        if prefs.typeface == .serif, let fd = base.fontDescriptor.withDesign(.serif), let serif = NSFont(descriptor:fd,size:size) { return serif }
        return base
    }

    static func update(_ view:NSTextView, _ prefs:Preferences, scheme:ColorScheme, compact:Bool) {
        guard let storage = view.textStorage, !view.hasMarkedText() else { return }
        let colors = prefs.colors(scheme)
        func ink(_ key:String) -> NSColor { Brand.rgb(colors[key]!) }
        let accent = ink("primary"), fg = ink("ink"), muted = ink("muted")
        let text = storage.string
        let string = text as NSString
        let size: CGFloat = CGFloat(compact ? max(12,prefs.fontSize-1) : prefs.fontSize)
        let body = font(for:prefs,size:size)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineSpacing = max(2,CGFloat(prefs.leading-1.32)*size)
        paragraph.tabStops = []
        paragraph.defaultTabInterval = size*2.3
        let base:A = [.paragraphStyle:paragraph,.font:body,.foregroundColor:fg]
        view.insertionPointColor = accent
        view.selectedTextAttributes = [.backgroundColor:accent.withAlphaComponent(0.18)]
        view.defaultParagraphStyle = paragraph
        var range = NSRange(location:0,length:storage.length)
        if storage.length > 90000, let layout = view.layoutManager, let box = view.textContainer {
            var area = view.visibleRect
            area.origin.y -= view.textContainerOrigin.y
            let glyphs = layout.glyphRange(forBoundingRect:area.insetBy(dx:0,dy:-750),in:box)
            let chars = layout.characterRange(forGlyphRange:glyphs,actualGlyphRange:nil)
            let start = max(0,chars.location-1024)
            range = string.lineRange(for:.init(location:start,length:max(0,min(storage.length,NSMaxRange(chars)+1024)-start)))
        }
        func each(_ regex:NSRegularExpression,_ handler:(NSTextCheckingResult)->Void) {
            for match in regex.matches(in:text,range:range) { handler(match) }
        }
        func add(_ attrs:A,_ r:NSRange) { if r.length>0 { storage.addAttributes(attrs,range:r) } }
        storage.beginEditing()
        storage.setAttributes(base,range:range)
        if prefs.highlightSource {
            each(heading) { m in
                let hash = m.range(at:1)
                let depth = string.substring(with:hash).trimmingCharacters(in:.whitespaces).count
                let factor: CGFloat = (compact ? [1.55,1.34,1.18,1.08,1,1] : [1.91,1.47,1.25,1.12,1.06,1])[max(0,min(5,depth-1))]
                let para = paragraph.mutableCopy() as! NSMutableParagraphStyle
                para.paragraphSpacingBefore = depth > 1 ? size*0.35 : 0
                para.paragraphSpacing = size*0.12
                add([.font:font(for:prefs,size:size*factor,weight:.bold),.paragraphStyle:para],m.range)
                add([.foregroundColor:accent],hash)
            }
            each(bold) { m in
                if let f = storage.attribute(.font,at:m.range.location,effectiveRange:nil) as? NSFont {
                    add([.font:NSFontManager.shared.convert(f,toHaveTrait:.boldFontMask)],m.range)
                }
                add([.foregroundColor:accent],m.range(at:1))
                add([.foregroundColor:accent],.init(location:NSMaxRange(m.range)-2,length:2))
            }
            each(italic) { add([.obliqueness:0.16],$0.range) }
            each(highlight) { add([.backgroundColor:ink("warning").withAlphaComponent(0.15)],$0.range) }
            each(strike) { add([.strikethroughStyle:NSUnderlineStyle.single.rawValue,.foregroundColor:muted],$0.range) }
            each(lists) { add([.foregroundColor:accent,.font:font(for:prefs,size:size,weight:.semibold)],$0.range) }
            each(quote) { add([.foregroundColor:muted,.backgroundColor:accent.withAlphaComponent(0.07)],$0.range) }
            each(rule) { add([.foregroundColor:accent],$0.range) }
            each(link) { add([.foregroundColor:accent,.underlineStyle:NSUnderlineStyle.single.rawValue,.underlineColor:accent.withAlphaComponent(0.28)],$0.range) }
            let code = NSFont.monospacedSystemFont(ofSize:max(12,size*0.9),weight:.regular)
            each(inlineCode) { add([.foregroundColor:accent,.font:code,.backgroundColor:accent.withAlphaComponent(0.065)],$0.range) }
            each(block) { m in
                var attr = base
                attr[.foregroundColor] = ink("info")
                attr[.backgroundColor] = ink("panel")
                attr[.font] = code
                storage.setAttributes(attr,range:m.range)
            }
        }
        if prefs.paragraphFocus && storage.length>0 {
            let active = string.lineRange(for:MarkdownEdit.safe(view.selectedRange(),in:text))
            let dim:A = [.foregroundColor:muted.withAlphaComponent(0.62)]
            if active.location > 0 { add(dim,NSIntersectionRange(range,.init(location:0,length:active.location))) }
            let end = NSMaxRange(active)
            if end < storage.length { add(dim,NSIntersectionRange(range,.init(location:end,length:storage.length-end))) }
        }
        storage.endEditing()
        view.typingAttributes = base
    }
}
