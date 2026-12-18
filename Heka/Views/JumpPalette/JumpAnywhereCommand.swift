#if os(macOS)
import SwiftUI

struct JumpAnywhereCommand: Commands {
    @FocusedValue(\.workspacePresentation) private var presentation

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Button("Jump Anywhere…") { presentation?.isJumping.toggle() }
                .keyboardShortcut(.jumpAnywhere)
                .disabled(presentation == nil)
        }
    }
}
#endif
