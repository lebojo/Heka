import SwiftUI

struct AppUpdateBanner: View {
    @Environment(AppUpdates.self) private var updates

    var body: some View {
        if let release = updates.availableUpdate {
            Link(destination: release.url) {
                Label("Update available: \(release.name)", systemImage: "arrow.down.circle.fill")
            }
            .foregroundStyle(.tint)
            .help("Open the Heka \(release.name) release to download it")
        }
    }
}
