import AppKit

extension Workspace {
    func convertToFeishu(_ doc: Manuscript) {
        guard !convertingToFeishu else { notify("正在转换为飞书文档"); return }
        guard doc.editor?.view.hasMarkedText() != true else { fail("请先完成当前输入。"); return }
        let source = doc.url, markdown = doc.text
        guard markdown.contains(where:{ !$0.isWhitespace }) else { fail("文稿为空，请先添加正文。"); return }
        convertingToFeishu = true
        notify("正在转换「\(source.stem)」…")
        Task {
            defer { convertingToFeishu = false }
            do {
                let result = try await Task.detached(priority:.userInitiated) {
                    try FeishuExport.create(markdown,from:source)
                }.value
                doc.feishuURL = result.url
                let message = result.warning ?? "已创建飞书文档「\(source.stem)」"
                notify(message,error:result.warning != nil,actionLabel:"打开") { [weak self] in
                    self?.openFeishu(result.url)
                }
            } catch { fail(error.localizedDescription) }
        }
    }

    func openFeishu(_ url:URL) {
        if !NSWorkspace.shared.open(url) {
            notify("无法打开飞书文档",error:true,actionLabel:"复制链接") { [weak self] in
                self?.copy(url.absoluteString)
            }
        }
    }
}

private enum FeishuExport {
    struct Document {
        let url: URL
        var warning: String?
    }

    // A Finder launch normally has no Homebrew or npm directories on PATH.
    // Prefer the installed native CLI over its Node launcher when available.
    private static func executable(environment:inout [String:String]) throws -> URL {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let inherited = (environment["PATH"] ?? "").split(separator:":").map(String.init).filter{$0.hasPrefix("/")}
        let paths = inherited + ["/opt/homebrew/bin","/usr/local/bin",home+"/.local/bin",home+"/.npm-global/bin","/usr/bin","/bin"]
        environment["PATH"] = paths.joined(separator:":")
        for path in paths {
            let command = URL(fileURLWithPath:path).appendingPathComponent("lark-cli")
            guard fm.isExecutableFile(atPath:command.path) else {continue}
            let target = command.resolvingSymlinksInPath()
            if target.path.hasSuffix("/@larksuite/cli/scripts/run.js") {
                let binary = target.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("bin/lark-cli")
                if fm.isExecutableFile(atPath:binary.path) {return binary}
            }
            return command
        }
        throw FileFailure("未找到飞书 CLI。请先安装 lark-cli 并登录飞书账号。")
    }

    // Only put referenced images in the CLI's working directory. In particular,
    // embedded XML must not be able to select unrelated files beside the manuscript.
    private static func prepare(_ markdown:String,from source:URL,in directory:URL) throws -> (String,Int) {
        guard markdown.contains("![") else {return (markdown,0)}
        let origin = source.deletingLastPathComponent().normalized
        let text = NSMutableString(string:markdown)
        var images = [URL:String]()
        var skipped = 0
        for range in MarkdownCopy.destinations(in:markdown).reversed() {
            let raw = text.substring(with:range)
            let path = raw.hasPrefix("@") ? String(raw.dropFirst()) : raw
            guard !path.hasPrefix("#"), URL(string:path)?.scheme == nil else {continue}
            guard !path.hasPrefix("/"), let image = MarkdownCopy.localImage(path,in:origin) else {
                skipped += 1
                continue
            }
            if images[image] == nil {
                let name = "image-\(images.count).\(image.pathExtension.lowercased())"
                try FileManager.default.copyItem(at:image,to:directory.appendingPathComponent(name))
                images[image] = "@./" + name
            }
            if let reference = images[image] {text.replaceCharacters(in:range,with:reference)}
        }
        return (text as String,skipped)
    }

    static func create(_ markdown:String,from source:URL) throws -> Document {
        var environment = ProcessInfo.processInfo.environment
        let cli = try executable(environment:&environment)
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("OctoMark-\(UUID().uuidString)",isDirectory:true)
        try fm.createDirectory(at:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer {try? fm.removeItem(at:root)}
        let assets = root.appendingPathComponent("media",isDirectory:true)
        try fm.createDirectory(at:assets,withIntermediateDirectories:false)
        let (content,skipped) = try prepare(markdown,from:source,in:assets)

        // Regular file descriptors avoid pipe backpressure on long manuscripts.
        // Unlink immediately so neither the source nor CLI messages survive a crash.
        func stream(_ name:String,bytes:Data = Data()) throws -> FileHandle {
            let file = root.appendingPathComponent(name)
            try bytes.write(to:file,options:.withoutOverwriting)
            let handle = try FileHandle(forUpdating:file)
            try fm.removeItem(at:file)
            return handle
        }
        let input = try stream("input",bytes:Data(content.utf8))
        let output = try stream("output"), errors = try stream("errors")
        defer {try? input.close(); try? output.close(); try? errors.close()}
        let process = Process()
        process.executableURL = cli
        process.environment = environment
        process.currentDirectoryURL = assets
        process.arguments = ["docs","+create","--as","user","--title",source.stem,"--doc-format","markdown","--content","-"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        let finished = DispatchSemaphore(value:0)
        process.terminationHandler = { _ in finished.signal() }
        do {try process.run()} catch {throw FileFailure("无法启动 lark-cli，请检查飞书 CLI 的安装。")}
        guard finished.wait(timeout:.now()+300) == .success else {
            if process.isRunning {process.terminate()}
            throw FileFailure("转换超时，请先查看飞书云文档，避免重复创建。")
        }
        try output.seek(toOffset:0)
        try errors.seek(toOffset:0)
        let stdout = try output.read(upToCount:2_000_000) ?? Data()
        let stderr = try errors.read(upToCount:64_000) ?? Data()
        return try parse(stdout,errors:stderr,status:process.terminationStatus,skipped:skipped)
    }

    private typealias Object = [String:Any]

    private static func parse(_ output:Data,errors:Data,status:Int32,skipped:Int) throws -> Document {
        let envelope = (try? JSONSerialization.jsonObject(with:output) as? Object) ?? [:]
        let data = envelope["data"] as? Object ?? envelope
        let document = data["document"] as? Object ?? data
        let failed = status != 0 || envelope["ok"] as? Bool == false || (envelope["code"] as? Int ?? 0) != 0
        if let url = documentLink(document) {
            var result = Document(url:url)
            if failed || (data["success"] as? Bool == false) {
                result.warning = "飞书已返回文档链接，部分内容可能未转换，请打开检查。"
            } else if skipped > 0 {
                result.warning = "已创建飞书文档，\(skipped) 处本地图片未上传。"
            }
            return result
        }
        // Never display the raw response, which may include document text or credentials.
        let details = (String(decoding:errors,as:UTF8.self) + String(decoding:output.prefix(8192),as:UTF8.self)).lowercased()
        if details.contains("insufficient_scope") || details.contains("permission denied") || details.contains("access denied") {
            throw FileFailure("飞书账号缺少创建云文档的权限，请检查 CLI 授权。")
        }
        if details.contains("auth login") || details.contains("unauthorized") || details.contains("not logged in") || details.contains("token expired") {
            throw FileFailure("请在终端运行 lark-cli auth login 登录飞书后重试。")
        }
        if details.contains("unknown flag") || details.contains("unknown command") {
            throw FileFailure("当前飞书 CLI 不支持 Markdown 转换，请更新 lark-cli。")
        }
        if details.contains("invalid path") || details.contains("unsafe file path") || details.contains("no such file") {
            throw FileFailure("请检查本地资源路径。仅支持文稿所在目录及子目录内的图片。")
        }
        throw FileFailure("未能确认转换结果，请先查看飞书云文档，避免重复创建。")
    }

    private static func documentLink(_ doc:Object) -> URL? {
        if let value = doc["url"] as? String, let url = URL(string:value),
           url.scheme?.lowercased() == "https",let host = url.host?.lowercased(),
           ["feishu.cn","larksuite.com"].contains(where:{host == $0 || host.hasSuffix("."+$0)}) {
            return url
        }
        if let id = doc["document_id"] as? String, !id.isEmpty,
           id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) {
            return URL(string:"https://www.feishu.cn/docx/"+id)
        }
        return nil
    }
}
