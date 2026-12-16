#if os(macOS)
import SwiftUI

struct TaskSettingsPane: View {
    var body: some View {
        Form {
            LinearSettingsSection()
            JiraSettingsSection()
        }
        .formStyle(.grouped)
    }
}
#endif
