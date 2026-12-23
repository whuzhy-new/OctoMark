// Compiled only into a disposable host by Tools/test-update.py.
import AppKit
import Sparkle

private let root = Bundle.main.bundleURL.deletingLastPathComponent()
private func logStep(_ text:String) {
    let file = root.appendingPathComponent("events.txt")
    let old = (try? String(contentsOf:file,encoding:.utf8)) ?? ""
    try! (old+text+"\n").write(to:file,atomically:true,encoding:.utf8)
}

@MainActor private final class TestDriver: InstallDriver {
    override func showUserInitiatedUpdateCheck(cancellation:@escaping ()->Void) {}
    override func showUpdateFound(with item:SUAppcastItem,state:SPUUserUpdateState,reply:@escaping (SPUUserUpdateChoice)->Void) {
        logStep("offer "+item.versionString)
        reply(.install)
    }
    override func showDownloadInitiated(cancellation:@escaping ()->Void) {}
    override func showDownloadDidReceiveExpectedContentLength(_ length:UInt64) {}
    override func showDownloadDidReceiveData(ofLength length:UInt64) {}
    override func showDownloadDidStartExtractingUpdate() { logStep("extract") }
    override func showExtractionReceivedProgress(_ progress:Double) {}
    override func showUpdateNotFoundWithError(_ error:Error,acknowledgement:@escaping ()->Void) {
        logStep("current")
        acknowledgement()
        NSApp.terminate(nil)
    }
    override func showUpdaterError(_ error:Error,acknowledgement:@escaping ()->Void) {
        let reported = error as NSError
        logStep("rejected \(reported.domain) \(reported.code)")
        acknowledgement()
        NSApp.terminate(nil)
    }
}

@MainActor @main private final class Probe:NSObject,NSApplicationDelegate {
    var updater:SPUUpdater?
    static func main() {
        let probe = Probe()
        let app = NSApplication.shared
        app.delegate = probe
        withExtendedLifetime(probe) { app.run() }
    }
    func applicationDidFinishLaunching(_ notification:Notification) {
        let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as! String
        logStep("started "+version)
        if version == "1.2.0" { NSApp.terminate(nil); return }
        let driver = TestDriver(hostBundle:.main,delegate:nil)
        driver.prepareForRestart = {logStep("flush");return true}
        let service = SPUUpdater(hostBundle:.main,applicationBundle:.main,userDriver:driver,delegate:nil)
        updater = service
        do {
            try service.start()
            service.checkForUpdates()
        } catch {
            logStep("configuration error \(error)")
            NSApp.terminate(nil)
        }
    }
}
