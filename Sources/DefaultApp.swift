import SwiftUI
import UniformTypeIdentifiers

@MainActor enum MarkdownAssociation {
    static let identifier = "studio.octomark.mac"
    static var type: UTType? {
        guard let type = UTType(filenameExtension:"md"),
              type == UTType(filenameExtension:"markdown"),type != .plainText,!type.isDynamic,
              type.identifier == "net.daringfireball.markdown" || type.preferredFilenameExtension == "md" else { return nil }
        return type
    }
    static var application:URL? {
        type.flatMap { NSWorkspace.shared.urlForApplication(toOpen:$0) }
    }
    static func isOctoMark(_ url:URL?) -> Bool {
        guard let url else {return false}
        return Bundle(url:url)?.bundleIdentifier == identifier
    }
    static var available:Bool {
        #if OCTOMARK_QA
        return false
        #else
        return Bundle.main.bundleIdentifier == identifier && type != nil
        #endif
    }
    static func install() async throws {
        guard available,let type else { throw FileFailure("当前版本不能更改系统关联。") }
        try await request({
            try await NSWorkspace.shared.setDefaultApplication(at:Bundle.main.bundleURL,toOpen:type)
        },verify:{isOctoMark(application)})
    }
    static func message(for error:Error) -> String {
        let e = error as NSError
        if e.code == NSUserCancelledError || e.code == -128 {return "已取消，原有关联保持不变。"}
        return error.localizedDescription
    }
    static func request(_ action:() async throws->Void,verify:()->Bool) async throws {
        try await action()
        guard verify() else {
            throw FileFailure("系统还没有切换默认应用。请重试，或在 Finder 的“显示简介”中选择 OctoMark 并点“全部更改”。")
        }
    }
}

struct DefaultAppControl: View {
    @State private var current: URL?
    @State private var pending = false
    @State private var failure = ""
    var name:String {
        guard let current else { return "未指定" }
        return (FileManager.default.displayName(atPath:current.path) as NSString).deletingPathExtension
    }
    var active:Bool { MarkdownAssociation.isOctoMark(current) }
    var body:some View {
        VStack(alignment:.leading,spacing:5) {
            HStack {
                Text("Markdown 默认应用")
                Spacer(minLength:8)
                HStack(spacing:7) {
                    if let current {
                        Image(nsImage:NSWorkspace.shared.icon(forFile:current.path))
                            .resizable().frame(width:21,height:21)
                    }
                    Text(name).foregroundStyle(Brand.muted).lineLimit(1)
                    if pending { ProgressView().controlSize(.small) }
                    else if active { Image(systemName:"checkmark.circle.fill").foregroundStyle(Brand.accent) }
                    else {
                        Button("设为 OctoMark") { change() }
                            .disabled(!MarkdownAssociation.available).accessibilityLabel("将 OctoMark 设为 Markdown 默认应用")
                    }
                }
            }
            .frame(minHeight:25)
            .motion(Motion.tab,value:pending)
            .motion(Motion.tab,value:current)
            if !failure.isEmpty { Text(failure).font(.callout).foregroundStyle(.red) }
            else {
                #if OCTOMARK_QA
                Text("走查版不修改系统默认应用。").font(.callout).foregroundStyle(Brand.muted)
                #else
                Text("用于 .md 和 .markdown 文件，不影响 .txt。").font(.callout).foregroundStyle(Brand.muted)
                #endif
            }
        }
        .motion(Motion.appear,value:failure.isEmpty)
        .padding(.vertical,9)
        .onAppear { current = MarkdownAssociation.application }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            current = MarkdownAssociation.application
        }
    }
    func change(){
        guard !pending else {return}
        pending = true; failure = ""
        Task {
            defer {current = MarkdownAssociation.application; pending = false}
            do { try await MarkdownAssociation.install() }
            catch {failure = MarkdownAssociation.message(for:error)}
        }
    }
}
