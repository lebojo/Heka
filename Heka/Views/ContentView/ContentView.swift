import SwiftUI
import AppKit

struct ContentView: View {
    @SceneStorage("inspectorVisible") private var inspectorVisible = true

    @Environment(SettingsStore.self) private var settings
    @Environment(FloatingTerminalStore.self) private var floating
    @Environment(InstalledAgents.self) private var installedAgents

    @State private var presentation = WorkspacePresentation()

    @Bindable var store: WorkspaceStore

    let window: WindowState
    let gitActionQueues: GitActionQueues

    private var isActive: Bool { store.activeWindow === window }

    private var floatingPresented: Binding<Bool> {
        Binding(get: { floating.isPresented && isActive }, set: { if isActive { floating.isPresented = $0 } })
    }

    private var pendingImport: Binding<RepositoryImport?> {
        Binding(get: { isActive ? store.pendingImport : nil }, set: { if isActive { store.pendingImport = $0 } })
    }

    private var errorPresented: Binding<Bool> {
        Binding(get: { store.errorMessage != nil && isActive }, set: { if !$0, isActive { store.errorMessage = nil } })
    }

    private var discardPresented: Binding<Bool> {
        Binding(get: { store.discardRequest?.windowID == window.id }, set: { if !$0 { store.discardRequest = nil } })
    }

    private var inspectorSource: LocalInspectorSource {
        LocalInspectorSource(store: store, settings: settings, installedAgents: installedAgents, gitActionQueues: gitActionQueues)
    }

    var body: some View {
        WorkspaceSplitView(
            inspectorVisible: $inspectorVisible,
            sidebar: WorkspaceSidebar()
                .environment(\.agentLaunch, settings.agentLaunch)
                .environment(\.removalConfirmations, settings.confirmations)
                .disabled(store.isReadOnly),
            detail: Group {
                if let context = window.selectedContext, let selected = window.selectedSubagent {
                    SubagentDetail(store: store, context: context, subagent: selected.subagent)
                } else if let context = window.selectedContext {
                    WindowTerminalDetail(store: store, window: window, context: context, source: inspectorSource)
                } else if let project = store.projects.first(where: { $0.id == window.selection.id }) {
                    ProjectQuickStartView(store: store, project: project).id(project.id)
                } else {
                    WorkspaceWelcomeView()
                }
            }
            .disabled(store.isReadOnly),
            inspector: WorkspaceInspector(context: window.selectedContext,
                                          source: inspectorSource)
                .disabled(store.isReadOnly)
        )
        .environment(\.workspaceVisible, window.isVisible)
        .overlay { DictationIndicator() }
        .safeAreaInset(edge: .top, spacing: 0) {
            if store.isReadOnly {
                HStack {
                    Label("Unreadable organization. Changes are disabled to protect your data.", systemImage: "exclamationmark.triangle")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Retry") { store.retryLoading() }
                }
                .font(Font.callout).padding(Spacing.l).background(Material.bar)
            } else if let error = store.persistenceError ?? store.coordination.persistenceError {
                HStack {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .lineLimit(2).help(error)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Retry Saving") { Task { try? await store.flushPersistence() } }
                }
                .font(Font.callout).padding(Spacing.l).background(Material.bar)
            }
        }
        .frame(minWidth: Dimension.Window.minWidth, minHeight: Dimension.Window.minHeight)
        .modifier(WorkspaceMonitors(store: store, gitActionQueues: gitActionQueues, isLeader: window.isLeader))
        .sheet(item: Bindable(presentation).sheet) { item in
            WorkspaceEditor(store: store, sheet: item, defaultLaunch: settings.agentLaunch, agents: ConversationAgent.allCases,
                            generic: installedAgents.generic)
        }
        .sheet(isPresented: floatingPresented) {
            FloatingTerminalView()
        }
        .sheet(isPresented: Bindable(presentation).coordinationTerminal.isPresent) {
            if let terminal = presentation.coordinationTerminal { CoordinationSheet(terminal: terminal) }
        }
        .sheet(isPresented: Bindable(presentation).isCloningRepository) {
            RepositoryCloneSheet()
        }
        .sheet(item: pendingImport, onDismiss: { if isActive { store.showNextImport() } }) { plan in
            RepositoryImportSheet(store: store, plan: plan)
        }
        .alert("Couldn’t Complete the Operation", isPresented: errorPresented) {
            Button("OK") { store.errorMessage = nil }
        } message: { Text(store.errorMessage ?? "") }
        .confirmationDialog("Discard unsaved changes?", isPresented: discardPresented, titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive) { store.confirmDiscard() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Your changes to \((store.discardRequest?.titles ?? []).formatted()) will be lost.") }
        .background { RemovalConfirmation() }
        .overlay {
            if presentation.isJumping { JumpPalette(inspectorVisible: $inspectorVisible) }
        }
        .environment(presentation)
        .focusedSceneValue(\.workspacePresentation, presentation)
    }
}
