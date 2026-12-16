import SwiftUI
import AppKit

struct ContentView: View {
    @AppStorage("inspectorVisible") private var inspectorVisible = true

    @Environment(AppVisibility.self) private var visibility
    @Environment(SettingsStore.self) private var settings
    @Environment(FloatingTerminalStore.self) private var floating

    @State private var presentation = WorkspacePresentation()

    @Bindable var store: WorkspaceStore

    let gitActionQueues: GitActionQueues

    private var inspectorSource: LocalInspectorSource {
        LocalInspectorSource(store: store, settings: settings, gitActionQueues: gitActionQueues)
    }

    var body: some View {
        WorkspaceSplitView(
            inspectorVisible: $inspectorVisible,
            sidebar: WorkspaceSidebar()
                .environment(\.agentLaunch, settings.agentLaunch)
                .environment(\.removalConfirmations, settings.confirmations)
                .disabled(store.isReadOnly),
            detail: Group {
                if let context = store.selectedContext, let selected = store.selectedSubagent {
                    SubagentDetail(store: store, context: context, subagent: selected.subagent)
                } else if let context = store.selectedContext {
                    TerminalDetail(store: store, context: context, source: inspectorSource)
                } else {
                    WorkspaceWelcomeView()
                }
            }
            .disabled(store.isReadOnly),
            inspector: WorkspaceInspector(context: store.selectedContext,
                                          source: inspectorSource)
                .disabled(store.isReadOnly)
        )
        .environment(\.workspaceVisible, visibility.isVisible)
        .safeAreaInset(edge: .top, spacing: 0) {
            if store.isReadOnly {
                HStack {
                    Label("Unreadable organization. Changes are disabled to protect your data.", systemImage: "exclamationmark.triangle")
                    Spacer()
                    Button("Retry") { store.retryLoading() }
                }
                .font(Font.callout).padding(Spacing.l).background(Material.bar)
            } else if let error = store.persistenceError {
                HStack {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .lineLimit(2).help(error)
                    Spacer()
                    Button("Retry Saving") { Task { try? await store.flushPersistence() } }
                }
                .font(Font.callout).padding(Spacing.l).background(Material.bar)
            }
        }
        .frame(minWidth: Dimension.Window.minWidth, minHeight: Dimension.Window.minHeight)
        .modifier(WorkspaceMonitors(store: store, gitActionQueues: gitActionQueues))
        .sheet(item: Bindable(presentation).sheet) { item in
            WorkspaceEditor(store: store, sheet: item, defaultLaunch: settings.agentLaunch, agents: ConversationAgent.allCases)
        }
        .sheet(isPresented: Bindable(floating).isPresented) {
            FloatingTerminalView()
        }
        .sheet(isPresented: Bindable(presentation).isCloningRepository) {
            RepositoryCloneSheet()
        }
        .sheet(item: $store.pendingImport, onDismiss: store.showNextImport) { plan in
            RepositoryImportSheet(store: store, plan: plan)
        }
        .alert("Couldn’t Complete the Operation", isPresented: $store.errorMessage.isPresent) {
            Button("OK") { store.errorMessage = nil }
        } message: { Text(store.errorMessage ?? "") }
        .confirmationDialog("Discard unsaved changes?", isPresented: $store.discardRequest.isPresent, titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive) { store.confirmDiscard() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Your changes to \((store.discardRequest?.titles ?? []).formatted()) will be lost.") }
        .background { RemovalConfirmation() }
        .environment(presentation)
        .focusedSceneValue(\.workspacePresentation, presentation)
    }
}
