import SwiftUI

struct MobileWorkspaceView: View {
    @AppStorage("mobileSessionDisplayMode") private var mode: SessionDisplayMode = .chat

    @Environment(\.scenePhase) private var scenePhase

    @State private var store = MobileWorkspaceStore()
    @State private var responder = MobileNotificationResponder.shared
    @State private var inspectorVisible = false
    @State private var settingsVisible = false

    private var isInBackground: Bool { scenePhase == .background }
    private var watchKey: String {
        "\(store.connectionID)|\(store.selection?.uuidString ?? "")|\(mode.rawValue)|\(store.wantsConnection)|\(isInBackground)"
    }

    var body: some View {
        WorkspaceSplitView(
            inspectorVisible: $inspectorVisible,
            sidebar: MobileSidebar(settingsVisible: $settingsVisible, store: store),
            detail: MobileSessionDetail(settingsVisible: $settingsVisible, inspectorVisible: $inspectorVisible, mode: mode, store: store),
            inspector: MobileInspectorPanel(store: store)
        )
        .environment(store.windowSelection)
        .sheet(isPresented: $settingsVisible) { MobileSettingsView(store: store) }
        .task(id: watchKey) {
            guard !isInBackground else { store.suspend(); return }
            await store.watch(prefersChat: mode == .chat)
        }
        .onChange(of: responder.openedTerminal, initial: true) { _, terminal in
            guard let terminal else { return }
            responder.openedTerminal = nil
            store.openNotifiedSession(terminal)
        }
        .alert("Couldn’t Complete the Operation", isPresented: $store.error.isPresent) {
            Button("OK") { store.error = nil }
        } message: { Text(store.error ?? "") }
    }
}
