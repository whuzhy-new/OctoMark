import Sparkle

// Sparkle asks before downloading. After that consent, a verified download
// can proceed straight to installation unless a local draft needs attention.
@MainActor class InstallDriver: SPUStandardUserDriver {
    var prepareForRestart: () -> Bool = { false }

    override func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        if prepareForRestart() {
            reply(.install)
        } else {
            // Keep Sparkle's retry UI. The normal termination delegate also
            // checks for changes made while the updater is waiting.
            super.showReady(toInstallAndRelaunch:reply)
        }
    }
}
