import Foundation

@main
struct CoreTest {
    static var count = 0
    static func check(_ value: @autoclosure () throws -> Bool, _ note: String) throws {
        if try !value() { throw FileFailure(note) }
        count += 1
        print("✓ \(note)")
    }
    static func main() {
        do { try run() } catch { print("FAIL",error.localizedDescription); exit(1) }
    }
    static func run() throws {
        let root = URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let library = Library(root:root)
        try library.prepare(samples:nil)
        var saved = Shelf()
        saved.tabs = ["旧版文稿.md"]
        saved.preferences.paper = .warm
        saved.preferences.fontSize = 21
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        let old = try encoder.encode(saved)
        try check(!String(decoding:old,as:UTF8.self).contains("renderStyleID") &&
                  (try decoder.decode(Shelf.self,from:old)).preferences == saved.preferences,"旧版无渲染风格字段时保留纸色和字号")
        saved.preferences.renderStyleID = "openai"
        let restored = try decoder.decode(Shelf.self,from:encoder.encode(saved))
        try check(restored.tabs == saved.tabs && restored.preferences == saved.preferences,"渲染风格随原有文稿设置恢复")
        var fonts = restored.preferences
        try check(fonts.readingTypeface == nil,"未指定字体时跟随所选排版")
        fonts.readingTypeface = .system
        try check(try decoder.decode(Preferences.self,from:encoder.encode(fonts)).readingTypeface == .system,"手动选择系统字体时单独保存")
        fonts.readingTypeface = nil
        try check(fonts == restored.preferences,"恢复风格推荐字体不改变原有设置")
        let s = "# 中英 text 🐙\n\n## Line 2\n\n```md\n# 假标题\n```\n\n- [x] 完成\n- [ ] 未完成\n\n标题 3\n---\n"
        let index = DocumentIndex.make(s)
        try check(index.headings.map(\.line) == [0,2,11],"大纲忽略围栏中的伪标题并识别 Setext")
        try check(index.taskTotal == 2 && index.taskDone == 1,"待办统计")
        try check(index.offset(at:2) == (s as NSString).range(of:"##").location,"UTF-16 光标位置")
        try check(index.line(at:s.utf16.count) == 13,"空末行定位")
        try check(DocumentIndex.make("一 二 三，Hello Mac 12").words == 6,"中英文混排的阅读单位")
        let crlf = Data([0xef,0xbb,0xbf]) + Data("首行\r\n末行".utf8)
        let file = try TextSource.load(crlf)
        try check(file.text == "首行\n末行" && (try file.format.bytes(file.text)) == crlf,"UTF-8 BOM / CRLF 原样往返")
        let other = Data([0xfe,0xff]) + "书页\n".data(using:.utf16BigEndian)!
        let utf = try TextSource.load(other)
        try check(utf.format.bytes(utf.text) == other,"UTF-16 BE 往返")
        try check((try? TextSource.load(Data([0,8,9]))) == nil,"二进制文件拒绝按文稿写入")
        try check((try? TextSource.load(Data([0xff,0xfe,97,0,97]))) == nil && (try? TextSource.load(Data([0xfe,0xff,0]))) == nil,"UTF-16 两种端序均拒绝不完整字节")
        try check((try? TextSource.Format().bytes("a\0b")) == nil,"拒绝保存不可读的空字符")
        try check(try file.format.bytes("首行\r\n末行") == crlf,"回车换行写回无重复 CR")
        try check(DocumentIndex.make("一\r\n二\r三").lineStarts == [0,2,4],"规范化换行与行索引一致")
        let maxSize = String(repeating:"a",count:TextSource.byteLimit)
        try check(try TextSource.Format().bytes(maxSize).count==TextSource.byteLimit,"24 MiB 边界可写")
        try check((try? TextSource.Format().bytes(maxSize+"z")) == nil && (try? file.format.bytes(maxSize)) == nil,"超出 24 MiB 或 BOM 导致超限时拒绝写入")
        let quoted = "> - [ ] 引用任务"
        try check(MarkdownEdit.toggle(quoted,line:0,checked:true)?.applying(quoted)=="> - [x] 引用任务","只改写引用任务的勾选状态")
        let nested = "- 父级\n    - [ ] 子项\n\n          - [ ] 缩进代码"
        try check(DocumentIndex.make(nested).tasks.map(\.line) == [1],"嵌套任务与缩进代码分开")
        try check(DocumentIndex.make("- 父级\n    - [ ] 子项\n\n        - [ ] 第三级").tasks.map(\.line)==[1,3],"三级子列表仍可勾选")
        let ignored = ["    - [ ] 代码","\t- [ ] 代码","> ```\n> - [ ] 代码\n> ```","- ```md\n  - [ ] 代码\n  ```","$$\n- [ ] 公式\n$$","1234567890. [ ] 超长编号"]
        try check(ignored.allSatisfy{DocumentIndex.make($0).taskTotal==0},"引用、列表围栏、公式、缩进代码和过长编号不计任务")
        try check(DocumentIndex.make("```\n- [ ] 代码\n````\n- [ ] 任务").tasks.map(\.line)==[3],"较长的关闭围栏终止代码")
        let url = library.files.appendingPathComponent("中文文稿.md")
        try crlf.write(to:url)
        let newer = try file.format.bytes("外部修改")
        try newer.write(to:url)
        let result = try library.save("我的修改",to:url,format:file.format,baseline:crlf,manual:true)
        guard case .changed = result else { throw FileFailure("异常覆盖") }
        try check(try Data(contentsOf:url) == newer,"外部改动不被覆盖")
        let draft = Recovery(path:url.path,text:"我的修改",date:.now,baseline:crlf,format:file.format)
        try library.saveDraft(draft)
        try check(library.readDraft(url)?.text == draft.text && library.draftPaths() == [url.path],"草稿跨会话恢复")
        library.clearDraft(url)
        try check(library.readDraft(url) == nil,"成功写回后清理草稿")
        _ = try library.save("定稿",to:url,format:file.format,baseline:newer,manual:true)
        try check(try Data(contentsOf:library.history(url)[0].url) == newer,"写前快照")
        try check(try TextSource.load(Data(contentsOf:url)).text == "定稿","可读回写")
        var errors: [String] = []
        let tree = FileNode.catalog(library.files,errors:&errors)
        try check(tree.files == [url] && errors.isEmpty,"文件夹扫描")
        try check(Library.matches("定稿",files:tree.files,buffers:[:],cancelled:{false}).first?.line == 0,"全文搜索定位")
        try check(Library.matches("临时",files:tree.files,buffers:[url.path:"第一行\n临时"],cancelled:{false}).first?.line == 1,"未保存修改也可搜索")
        var shelf = Shelf()
        shelf.stars = [url.path]
        shelf.positions[url.path] = .init(line:7, fraction:0.3, progress:0.4,caret:54)
        try library.writeShelf(shelf)
        try check(try library.readShelf().positions[url.path]?.caret == 54,"阅读位置恢复")
        func changed(_ text:String,_ action:EditAction)->String {
            MarkdownEdit.apply(action,text:text,selection:.init(location:0,length:text.utf16.count)).applying(text)
        }
        try check(changed("行一\n行二",.ordered)=="1. 行一\n2. 行二","多行有序列表")
        let prose = "行一\n\n行二\n\n行三"
        let whole = NSRange(location:0,length:prose.utf16.count)
        let numbered = MarkdownEdit.apply(.ordered,text:prose,selection:whole,reading:true).applying(prose)
        try check(numbered=="1. 行一\n\n2. 行二\n\n3. 行三","跨段有序列表跳过段落间隔")
        try check(MarkdownEdit.apply(.ordered,text:numbered,selection:NSRange(location:0,length:numbered.utf16.count),reading:true).applying(numbered)==prose,"跨段取消有序列表保留原间隔")
        try check(changed("1. 行一\n2. 行二",.ordered)=="行一\n行二","取消有序列表")
        try check(changed("- [x] 甲\n- [ ] 乙",.task)=="甲\n乙","已完成与未完成任务一起取消格式")
        try check(changed("- [x] 甲",.list)=="- 甲","任务改为无序列表")
        try check(changed("**折页**",.italic)=="***折页***","加粗再叠加斜体")
        let selection = MarkdownEdit.safe(.init(location:2,length:1),in:"字🐙形")
        try check(selection == NSRange(location:1,length:2),"防止拆开代理对")
        try check(MarkdownEdit.continuation(text:"```\n- code",selection:.init(location:10,length:0))==nil,"代码中输入列表标记保持原样")
        try check(MarkdownEdit.continuation(text:"19) text",selection:.init(location:8,length:0))?.value=="\n20) ","自动续写编号")
        for (input,expected) in [
            ("- ▏甲","▏甲"),("1. 甲\n2. ▏**乙**\n3. 丙","1. 甲\n\n▏**乙**\n\n3. 丙"),
            ("* [x] ▏任务","▏任务"),("19) ▏内容","▏内容"),("- 父\n  - ▏子","- 父\n\n  ▏子"),
            ("> - 甲\n> - ▏乙","> - 甲\n>\n> ▏乙"),("- 甲🐙\n- ▏","- 甲🐙\n\n▏")
        ] {
            let source = input.replacingOccurrences(of:"▏",with:"")
            let at = (input as NSString).range(of:"▏").location
            let edit = MarkdownEdit.removeListMarker(text:source,selection:NSRange(location:at,length:0))
            try check(edit?.applying(source)==expected.replacingOccurrences(of:"▏",with:"")
                      && edit?.selection.location==(expected as NSString).range(of:"▏").location,"列表退格只去掉标记 "+input)
        }
        for text in ["- 甲","1. 甲乙","~~~md\n- ","    - ","> ","# ","- [x] 任务"] {
            let at = text=="- [x] 任务" ? 2 : text.utf16.count
            try check(MarkdownEdit.removeListMarker(text:text,selection:.init(location:at,length:0))==nil,"非列表文字起点保持默认退格 "+text)
        }
        try check(MarkdownEdit.removeListMarker(text:"- 甲",selection:.init(location:2,length:1))==nil,"有选区时优先删除选区")
        try check(changed("",.table(2,3)).contains("| 列 1 | 列 2 | 列 3 |"),"生成三列表格")
        try check(changed("```\n~~~",.codeBlock).hasPrefix("````\n"),"代码中包含围栏时加长定界符")
        try check(MarkdownEdit.matches("A b a b","a",exact:false).count==2,"不区分大小写查找")
        let destination = root.appendingPathComponent("另存")
        let img = library.files.appendingPathComponent("assets")
        let copied = destination.appendingPathComponent("assets")
        try FileManager.default.createDirectory(at:img,withIntermediateDirectories:true)
        try FileManager.default.createDirectory(at:copied,withIntermediateDirectories:true)
        let picture = "古 城.png"
        let simulated = Data([1,2,3,4])
        try simulated.write(to:img.appendingPathComponent(picture))
        try Data([5,6,7]).write(to:copied.appendingPathComponent(picture))
        try simulated.write(to:img.appendingPathComponent("不应复制.png"))
        let text = "![照片](assets/古%20城.png)\n![相同](<assets/古 城.png>)\n`![例子](assets/不应复制.png)`\n```\n![说明](assets/不应复制.png)\n```\n![缺失](assets/不存在.png)\n![在线](https://example.com/外部.png)"
        let target = destination.appendingPathComponent("记录.md")
        let outcome = try MarkdownCopy.write(text,from:url,to:target,withImages:true)
        try check(outcome.count == 1 && outcome.skipped == 1,"相同图片只复制一次，保留缺图提示")
        try check((try Data(contentsOf:copied.appendingPathComponent(picture))) == Data([5,6,7]),"导出图片不覆盖同名旧文件")
        try check(outcome.text.removingPercentEncoding?.components(separatedBy:"古 城 2.png").count == 3,"两处相同图片更新为同一个链接")
        try check(!FileManager.default.fileExists(atPath:copied.appendingPathComponent("不应复制.png").path),"忽略代码示例及未引用图片")
        try check((try String(contentsOf:target,encoding:.utf8))==outcome.text,"Markdown 副本写入一致")
        let untouched = try MarkdownCopy.write(text,from:url,to:target,withImages:false)
        try check(untouched.text==text && untouched.count==0,"只另存文字时保持源码原样")
        try simulated.write(to:library.files.appendingPathComponent("P.png"))
        let images = ["![][图]\n\n[图]: P.png","![图][图]\n\n[图]:\n  P.png","![图](\n  P.png\n)","段落\n    ![图](P.png)","![图][标签  A]\n\n[标签 a]: P.png","![图](P.png \"标题\")"]
        for sample in images {
            let copy = try MarkdownCopy.write(sample,from:url,to:target,withImages:true)
            try check(copy.text.contains("assets/P.png") && copy.skipped==0,"识别图片语法 \(sample.debugDescription)")
        }
        let literal = ["- ```md\n  ![图](P.png)\n  ```","> ~~~\n> ![图](P.png)\n> ~~~","$$\n![图](P.png)\n$$","`代码\n![图](P.png)\n结束`","![图](P.png \"说明\"","    ![图](P.png)"]
        for sample in literal {
            let copy = try MarkdownCopy.write(sample,from:url,to:target,withImages:true)
            try check(copy.text==sample && copy.skipped==0 && copy.count==0,"跳过非图片语法 \(sample.debugDescription)")
        }
        let long = (1...1100).map { "## 第 \($0) 节\n\n- [ ] 正文\n" }.joined(separator:"\n")
        let chapters="# 总览\n### 甲\n小节\n#### 细节\n### 甲\n末尾\n# 下一章"
        let toc=DocumentIndex.make(chapters)
        let branch=toc.outline[1]
        try check(toc.visibleOutline(folded:[branch.id]).map(\.heading.line)==[0,1,4,6],"大纲折叠只影响本分支，跳级标题与重名标题独立")
        try check(toc.section(branch.id,in:chapters)=="### 甲\n小节\n#### 细节\n","复制整节包含下级内容，止于同级标题")
        try check(DocumentIndex.make("前言\n\n"+chapters).outline[1].id==branch.id,"标题之前插入正文保留分支身份")
        try check(DocumentIndex.make(long).headings.count == 1100 && DocumentIndex.make(long).taskTotal==1100,"千节长文目录和任务索引")
        print("\(count) checks passed")
    }
}
