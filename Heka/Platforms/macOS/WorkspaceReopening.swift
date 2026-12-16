import SwiftUI

struct WorkspaceReopening: ViewModifier {
    @Environment(\.openWindow) private var openWindow

    let delegate: ApplicationDelegate

    func body(content: Content) -> some View {
        content.onAppear { delegate.openWorkspace = { openWindow(value: WindowSeed()) } }
    }
}
