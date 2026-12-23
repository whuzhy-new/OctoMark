import Foundation
import AppKit
import UniformTypeIdentifiers
for ext in ["md","markdown","mdown","txt","rtf"] {
    let type = UTType(filenameExtension:ext)!
    let app = NSWorkspace.shared.urlForApplication(toOpen:type)
    print(ext,type.identifier,app?.path ?? "未设置",Bundle(url:app ?? URL(fileURLWithPath:"/"))?.bundleIdentifier ?? "")
}
if let path = CommandLine.arguments.dropFirst().first {
    let actual = URL(fileURLWithPath:path)
    print("文件打开应用",NSWorkspace.shared.urlForApplication(toOpen:actual)?.path ?? "未设置")
}
