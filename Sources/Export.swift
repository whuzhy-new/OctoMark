import SwiftUI
import WebKit
import PDFKit
import UniformTypeIdentifiers

enum OutputKind { case html, pdf, print, rich }

@MainActor
final class Publication {
    private let bridge: ReaderBridge
    private let doc: Manuscript
    private let web: WKWebView
    init(_ source: Manuscript,app: Workspace) {
        let model = Manuscript(url:source.url,source:.init(text:source.text,format:source.format),data:Data(),mode:.read,position:.init())
        doc = model
        bridge = ReaderBridge(doc:model,app:app)
        var prefs = app.prefs
        prefs.paper = .light
        prefs.fontSize = 16
        prefs.measure = 760
        web = bridge.create()
        web.frame = NSRect(x:0,y:0,width:800,height:1000)
        bridge.schedule(scheme:.light,preferences:prefs,compact:false)
    }

    func stop() { bridge.stop() }

    func prepare() async throws {
        try await bridge.waitForLayout()
        _ = try await web.callAsyncJavaScript("""
            const pending = [...document.images].filter(el => el.src.startsWith('data:')).map(el => el.decode().catch(()=>{}));
            await Promise.all(pending); await document.fonts.ready; return true;
            """,arguments:[:],in:nil,contentWorld:.page)
    }

    func html() async throws -> String {
        let body = try await web.callAsyncJavaScript("return window.paperAPI.exportBody()",arguments:[:],in:nil,contentWorld:.page)
        guard let value = body as? String,let root = Bundle.main.resourceURL else { throw FileFailure("未能获取排版内容。") }
        let css = try String(contentsOf:root.appendingPathComponent("Reader/document.css"),encoding:.utf8)
        let title = doc.displayName.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;").replacingOccurrences(of:">",with:"&gt;")
        return """
        <!doctype html>
        <html lang="zh-Hans">
        <head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data: https:; style-src 'unsafe-inline'; font-src data:; base-uri 'none'; form-action 'none'">
        <title>\(title)</title>
        <style>\(css)</style></head>
        <body>\(value)</body>
        </html>
        """
    }

    /// The web view generates real vector PDF content, including selectable Chinese type.
    /// Pagination uses visual line boxes so an off-screen WKWebView cannot enter a
    /// repeated-page cycle with NSPrintOperation.
    func pdfData() async throws -> Data {
        let page = CGRect(x:0,y:0,width:595.28,height:841.89)
        let width:CGFloat = 680
        let margin:CGFloat = 42.64
        web.frame = .init(x:0,y:0,width:width,height:1008)
        let scale = (page.width-margin*2)/width
        let maxHeight = Int(floor((page.height-2*margin)/scale))
        let raw = try await web.callAsyncJavaScript("return await paperAPI.pageLayout(height)",
            arguments:["height":maxHeight],in:nil,contentWorld:.page)
        guard let layout = raw as? [String:Any],let pages = layout["pages"] as? [[Int]],
              let total = layout["total"] as? Int, !pages.isEmpty, pages.count<=1200,
              let end = pages.last, end.count==2, end[0]+end[1]>=total else {
            throw FileFailure("未能计算分页。对于超长文稿，请拆分后导出。")
        }
        let store = NSMutableData()
        var media = page
        let metadata = [kCGPDFContextTitle as String:doc.displayName,kCGPDFContextCreator as String:"OctoMark"]
        guard let consumer = CGDataConsumer(data:store),let context = CGContext(consumer:consumer,mediaBox:&media,metadata as CFDictionary) else {
            throw FileFailure("无法创建 PDF 文档。")
        }
        var index = 0
        for pair in pages {
            try Task.checkCancellation()
            guard pair.count==2,pair[0]==index,pair[1]>0,pair[1]<=maxHeight else {throw FileFailure("分页位置无效。")}
            let height = CGFloat(pair[1])
            let config = WKPDFConfiguration()
            config.rect = NSRect(x:0,y:CGFloat(pair[0]),width:width,height:height)
            let bytes = try await web.pdf(configuration:config)
            guard let source = CGDataProvider(data:bytes as CFData),let pdf = CGPDFDocument(source),let slice = pdf.page(at:1) else {
                throw FileFailure("无法生成文稿页面。")
            }
            let rect = CGRect(x:margin,y:page.height-margin-height*scale,width:width*scale,height:height*scale)
            context.beginPDFPage(nil)
            context.saveGState()
            context.clip(to:rect)
            context.concatenate(slice.getDrawingTransform(.mediaBox,rect:rect,rotate:0,preserveAspectRatio:true))
            context.drawPDFPage(slice)
            context.restoreGState()
            context.endPDFPage()
            index += pair[1]
            await Task.yield()
        }
        context.closePDF()
        guard store.length>256 else {throw FileFailure("PDF 文件为空。")}
        return PDFText.searchable(store as Data,source:doc.text,pageCount:pages.count)
    }
    func printDocument(pdf:URL? = nil) async throws -> Bool {
        let data = try await pdfData()
        if let pdf {
            try data.write(to:pdf,options:.atomic)
            return true
        }
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        guard let pdfFile = PDFDocument(data:data),
              let job = pdfFile.printOperation(for:info,scalingMode:.pageScaleDownToFit,autoRotate:true)
        else { throw FileFailure("无法打开打印预览。") }
        job.jobTitle = doc.displayName
        return job.run()
    }
}

extension Workspace {
    func export(_ doc: Manuscript, as kind: OutputKind) {
        guard !exporting else { notify("正在准备导出"); return }
        var output: URL?
        if kind == .html || kind == .pdf {
            let panel = NSSavePanel()
            let ext = kind == .html ? "html" : "pdf"
            panel.allowedContentTypes = [kind == .html ? .html : .pdf]
            panel.nameFieldStringValue = doc.displayName + "." + ext
            panel.prompt = "导出"
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let url = panel.url else { return }
            output = url
        }
        exporting = true
        let publication = Publication(doc,app:self)
        Task { @MainActor in
            defer { publication.stop(); exporting = false }
            do {
                try await publication.prepare()
                if kind == .print {
                    _ = try await publication.printDocument()
                    return
                }
                if kind == .rich {
                    let html = try await publication.html()
                    let board = self.pasteboard
                    let item = NSPasteboardItem()
                    let hasHTML = item.setString(html,forType:.html)
                    let plain = (try? NSAttributedString(data:Data(html.utf8),options:[.documentType:NSAttributedString.DocumentType.html,.characterEncoding:String.Encoding.utf8.rawValue],documentAttributes:nil))
                    if let plain, let rtf = plain.rtf(from:NSRange(location:0,length:plain.length),documentAttributes:[:]) {
                        _ = item.setData(rtf,forType:.rtf)
                    }
                    guard hasHTML,item.setString(plain?.string ?? doc.text,forType:.string) else {throw FileFailure("无法准备富文本。")}
                    board.clearContents()
                    guard board.writeObjects([item]) else {throw FileFailure("剪贴板写入失败。")}
                    notify("已复制富文本")
                    return
                }
                guard let output else { return }
                if kind == .pdf {
                    let data = try await publication.pdfData()
                    try data.write(to:output,options:.atomic)
                } else {
                    try await publication.html().write(to:output,atomically:true,encoding:.utf8)
                }
                notify("已导出「\(output.lastPathComponent)」",actionLabel:"显示"){ self.reveal(output) }
            } catch { fail("导出失败。\(error.localizedDescription)") }
        }
    }
}
