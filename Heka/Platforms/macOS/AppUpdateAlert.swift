import AppKit

@MainActor enum AppUpdateAlert {
    static func present(_ check: AppUpdateCheck, currentVersion: String) {
        let alert = NSAlert()
        switch check {
        case .available(let release):
            alert.messageText = String(localized: "Heka \(release.name) is available")
            alert.informativeText = String(localized: "You’re using version \(currentVersion). Open the release to download the update.")
            alert.addButton(withTitle: String(localized: "View Release"))
            alert.addButton(withTitle: String(localized: "Later"))
            if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(release.url) }
        case .upToDate:
            alert.messageText = String(localized: "You’re up to date")
            alert.informativeText = String(localized: "Heka \(currentVersion) is the latest version.")
            alert.runModal()
        case .failed(let reason):
            alert.alertStyle = .warning
            alert.messageText = String(localized: "Couldn’t check for updates")
            alert.informativeText = reason
            alert.runModal()
        }
    }
}
