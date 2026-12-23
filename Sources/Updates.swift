import SwiftUI
import Sparkle

@MainActor final class AppUpdates: ObservableObject {
    static let shared = AppUpdates()
    @Published private(set) var canCheck = false
    @Published private(set) var automatic = true
    @Published private(set) var lastCheck: Date?
    @Published private(set) var error: String?
    private var updater: SPUUpdater?

    func start(prepareForRestart: @escaping () -> Bool) {
        guard updater == nil else { return }
        let driver = InstallDriver(hostBundle:.main,delegate:nil)
        driver.prepareForRestart = prepareForRestart
        let service = SPUUpdater(hostBundle:.main,applicationBundle:.main,userDriver:driver,delegate:nil)
        do {
            try service.start()
            updater = service
            service.publisher(for:\.canCheckForUpdates).assign(to:&$canCheck)
            service.publisher(for:\.automaticallyChecksForUpdates).assign(to:&$automatic)
            service.publisher(for:\.lastUpdateCheckDate).assign(to:&$lastCheck)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func setAutomatic(_ enabled:Bool) {
        updater?.automaticallyChecksForUpdates = enabled
    }
    func check() {
        guard canCheck else { return }
        updater?.checkForUpdates()
    }
}

struct CheckForUpdatesButton: View {
    @ObservedObject private var updates = AppUpdates.shared
    var body:some View {
        Button("检查更新…") { updates.check() }.disabled(!updates.canCheck)
    }
}

struct UpdateSettings: View {
    @ObservedObject private var updates = AppUpdates.shared
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("软件更新").font(.headline)
                Spacer()
                CheckForUpdatesButton()
            }
            if let error = updates.error {
                Text(error).font(.callout).foregroundStyle(Brand.muted)
            } else {
                Toggle("自动检查更新",isOn:Binding(get:{updates.automatic},set:updates.setAutomatic))
                    .toggleStyle(.switch).controlSize(.small)
                Text("从 GitHub 检查新版本。确认更新后，OctoMark 会下载并验证安装包，保存草稿后自动替换应用并重启。")
                    .font(.callout).foregroundStyle(Brand.muted).fixedSize(horizontal:false,vertical:true)
                if let date = updates.lastCheck {
                    Text("上次检查于 \(date.formatted(date:.abbreviated,time:.shortened))")
                        .font(.caption).foregroundStyle(Brand.muted)
                }
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.45),in:.rect(cornerRadius:13))
        .motion(Motion.fold,value:updates.lastCheck != nil)
    }
}
