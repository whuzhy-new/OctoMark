import SwiftUI
import WebKit
@MainActor enum QAController {
    static func runIfRequested(_ app:Workspace) {
        if ProcessInfo.processInfo.arguments.contains("--motion") {
            Task { @MainActor in
                do { try await MotionChecks.run(app) }
                catch { print("MOTION FAIL",error.localizedDescription) }
                NSApp.terminate(nil)
            }
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--test") {
            Task { @MainActor in
                do { try await Integration(app).run() }
                catch { print("INTEGRATION FAIL",error.localizedDescription) }
                NSApp.terminate(nil)
            }
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--tour") {
            Task { @MainActor in
                do { try await Capture.tour(app) }catch{ print("TOUR FAIL",error) }
                NSApp.terminate(nil)
            };return
        }
        guard ProcessInfo.processInfo.arguments.contains("--smoke") else {return}
        Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds:1_700_000_000)
                guard let doc = app.active, let bridge = doc.reader, let web = bridge.web else { throw FileFailure("没有正文") }
                try await bridge.waitForLayout()
                let state = try await web.evaluateJavaScript("[document.querySelector('article h1')?.innerText,document.images[0]?.naturalWidth, document.querySelectorAll('input').length]",in:nil,contentWorld:.page)
                print("READER",state ?? "nil")
                guard let heading = (state as? [Any])?.first as? String,heading.contains("OctoMark") else {throw FileFailure("首次打开错误")}
                app.newDocument(name:"独立走查样本")
                app.setMode(.edit)
                try await Task.sleep(nanoseconds:500_000_000)
                guard let d = app.active,let editor = d.editor else {throw FileFailure("编辑器未启动")}
                editor.apply(.literal("# 测试\n\n只在独立空间验证。",range:.init(location:0,length:0)))
                guard d.dirty,app.save(d),try String(contentsOf:d.url,encoding:.utf8) == d.text else {throw FileFailure("保存异常")}
                print("SAVE",d.url.path)
                print("SMOKE PASS")
                NSApp.terminate(nil)
            }catch {print("SMOKE FAIL",error);NSApp.terminate(nil)}
        }
    }
}
