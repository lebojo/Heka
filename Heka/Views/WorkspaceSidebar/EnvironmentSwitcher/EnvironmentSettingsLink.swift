#if os(macOS)
import SwiftUI

struct EnvironmentSettingsLink: View {
    let title: LocalizedStringKey
    let systemImage: String

    var body: some View {
        SettingsLink {
            Label(title, systemImage: systemImage)
        }
    }
}
#endif
