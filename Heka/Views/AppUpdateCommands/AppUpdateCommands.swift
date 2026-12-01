import SwiftUI

struct AppUpdateCommands: Commands {
    let updates: AppUpdates

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…", action: checkForUpdates)
                .disabled(updates.isChecking)
        }
    }

    private func checkForUpdates() {
        Task { @MainActor in
            AppUpdateAlert.present(await updates.checkNow(), currentVersion: updates.currentVersion)
        }
    }
}
