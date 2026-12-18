#if os(macOS)
import SwiftUI

struct SharedElsewhereView: View {
    let store: WorkspaceStore
    let window: WindowState
    let name: String

    var body: some View {
        ContentUnavailableView {
            Label("Shown in another window", systemImage: "macwindow.on.rectangle")
        } description: {
            Text("“\(name)” is open in another Heka window. A terminal can be shown in one window at a time. Its process keeps running.")
        } actions: {
            Button("Show Here") { store.showHere(window) }
                .buttonStyle(.borderedProminent)
            Button("Go to That Window") { store.focusOwner(of: window) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.surface)
        .navigationTitle(name)
    }
}
#endif
