#if os(macOS)
import SwiftUI

struct WindowTerminalDetail: View {
    let store: WorkspaceStore
    let window: WindowState
    let context: TerminalContext
    let source: any InspectorSource

    var body: some View {
        if !window.isRegistered {
            Color.surface
        } else if store.displayOwnership.shownElsewhere(window.id) != nil {
            SharedElsewhereView(store: store, window: window, name: context.terminal.name)
        } else {
            TerminalDetail(store: store, context: context, source: source)
        }
    }
}
#endif
