#if os(macOS)
import SwiftUI

struct AutomationsCommand: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .windowList) {
            Button("Automations") { openWindow(id: AutomationsView.windowID) }
        }
    }
}
#endif
