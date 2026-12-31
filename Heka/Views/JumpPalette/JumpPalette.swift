#if os(macOS)
import SwiftUI

struct JumpPalette: View {
    @AppStorage(SettingsTab.storageKey) private var settingsTab = SettingsTab.general
    @SceneStorage("inspectorTab") private var inspectorTab: InspectorTab = .files

    @Environment(WorkspaceStore.self) private var store
    @Environment(EnvironmentStore.self) private var environments
    @Environment(\.openSettings) private var openSettings
    @Environment(SettingsStore.self) private var settings
    @Environment(FloatingTerminalStore.self) private var floating
    @Environment(WorkspacePresentation.self) private var presentation

    @State private var index = JumpIndex(JumpSource())
    @State private var results: [JumpItem] = []
    @State private var query = ""
    @State private var generation = 0
    @State private var selection: JumpTarget?
    @State private var keyboard = JumpPaletteKeyboard()

    @FocusState private var isSearching: Bool

    @Binding var inspectorVisible: Bool

    private var emptyMessage: String? {
        guard results.isEmpty else { return nil }
        if index.isEmpty { return String(localized: "Nothing to jump to yet. Add a project to see its worktrees and terminals here.") }
        return String(localized: "No match for “\(query.trimmingCharacters(in: .whitespaces))”. Try fewer letters, or part of a project, branch or terminal name.")
    }

    private var commands: [JumpCommand] {
        let imports: [ShortcutAction] = store.canImport ? [.addProject, .importFolder, .newVirtualFolder] : []
        let terminal: [ShortcutAction] = store.selectedContext == nil ? [] : [.newTerminal, .splitRight, .splitDown, .revealInSidebar]
        let actions = (terminal + imports + [.floatingTerminal]).map {
            JumpCommand(target: .command($0), title: String(localized: $0.title), symbol: "command", shortcut: $0.symbols)
        }
        let panes = SettingsTab.allCases.map {
            JumpCommand(target: .settings($0), title: String(localized: "Settings: \(String(localized: $0.title))"), symbol: $0.systemImage)
        }
        let inspector = JumpCommand(target: .toggleInspector, title: inspectorVisible ? String(localized: "Hide Inspector") : String(localized: "Show Inspector"),
                                    symbol: "sidebar.right")
        let tasks = JumpCommand(target: .showTasks, title: String(localized: "Open Tasks"), symbol: InspectorTab.tasks.symbol)
        let contextual = store.selectedContext == nil ? [] : [tasks, JumpCommand(target: .showCoordination, title: String(localized: "Open Coordination of This Terminal"),
                                                              symbol: "point.3.connected.trianglepath.dotted")]
        return actions + panes + [inspector] + contextual
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Spacing.m) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.textSecondary).accessibilityHidden(true)
                TextField("Jump to a project, worktree, terminal or command", text: $query)
                    .textFieldStyle(.plain)
                    .focused($isSearching)
            }
            .font(Font.title3)
            .padding(Spacing.xl)
            Divider()
            if let emptyMessage {
                Text(emptyMessage)
                    .font(Font.l).foregroundStyle(Color.textSecondary).multilineTextAlignment(.center)
                    .padding(Spacing.xxl).frame(maxWidth: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(results) { item in
                                Button { open(item, revealingOnly: false) } label: {
                                    JumpPaletteRow(item: item, isSelected: item.id == selection)
                                }
                                .buttonStyle(.plain)
                                .id(item.id)
                            }
                        }
                        .padding(Spacing.s)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: Dimension.JumpPalette.resultsMaxHeight)
                    .fixedSize(horizontal: false, vertical: true)
                    .onChange(of: selection) { _, selected in
                        if let selected { proxy.scrollTo(selected) }
                    }
                }
            }
            Divider()
            Text("↩ Jump   ⌘↩ Reveal in Sidebar   ↑↓ Select   esc Close")
                .font(Font.s).foregroundStyle(Color.textTertiary)
                .padding(.horizontal, Spacing.xl).padding(.vertical, Spacing.m)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: Dimension.JumpPalette.width)
        .background(Material.regular, in: RoundedRectangle(cornerRadius: Radius.l))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.l).strokeBorder(Color.textTertiary.opacity(0.4), lineWidth: Stroke.hairline)
        }
        .shadow(color: Color.popupShadow, radius: Spacing.xl, y: Spacing.m)
        .padding(.top, Dimension.JumpPalette.topInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            Color.clear.contentShape(.rect).onTapGesture(perform: close).accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Jump Anywhere…")
        .onAppear {
            keyboard.start(handling: handle)
            rebuildIndex()
            results = index.results(matching: "")
            selection = results.first?.id
            isSearching = true
        }
        .onDisappear {
            keyboard.stop {
                store.isRevealPending ? nil : store.selectedContext.flatMap { store.sessions.session($0.terminal.id)?.view }
            }
        }
        .task(id: Search(query: query, generation: generation)) { await search() }
    }

    private struct Search: Equatable {
        var query: String
        var generation: Int
    }

    private func rebuildIndex() {
        index = JumpIndex(JumpSource(workspaces: environments.summaries, activeWorkspace: store.activeWorkspaceID, folders: store.folders, projects: store.projects,
                                     commands: commands, recentTerminals: store.recentTerminals,
                                     selectedTerminal: store.selectedContext?.terminal.id,
                                     summary: store.terminalSummary, branch: store.branch(at:)))
        generation += 1
    }

    private func search() async {
        let found = await index.search(query)
        guard !Task.isCancelled else { return }
        results = found
        selection = results.first?.id
    }

    private func handle(_ key: JumpPaletteKey) {
        switch key {
        case .previous: moveSelection(by: -1)
        case .next: moveSelection(by: 1)
        case .jump: openSelection(revealingOnly: false)
        case .reveal: openSelection(revealingOnly: true)
        case .close: close()
        }
    }

    private func moveSelection(by offset: Int) {
        guard let current = results.firstIndex(where: { $0.id == selection }) else {
            selection = results.first?.id
            return
        }
        selection = results[min(max(current + offset, 0), results.count - 1)].id
    }

    private func openSelection(revealingOnly: Bool) {
        guard let item = results.first(where: { $0.id == selection }) else { return }
        open(item, revealingOnly: revealingOnly)
    }

    private func open(_ item: JumpItem, revealingOnly: Bool) {
        switch item.target {
        case .command(let action):
            close()
            run(action)
            return
        case .settings(let tab):
            close()
            settingsTab = tab
            openSettings()
            return
        case .toggleInspector:
            close()
            inspectorVisible.toggle()
            return
        case .showTasks:
            close()
            inspectorTab = .tasks
            inspectorVisible = true
            return
        case .showCoordination:
            close()
            presentation.coordinationTerminal = store.selectedContext?.terminal.id
            return
        default:
            break
        }
        do {
            try store.reveal(item.target, revealingOnly: revealingOnly)
            close()
        } catch {
            store.errorMessage = error.localizedDescription
            rebuildIndex()
        }
    }

    private func run(_ action: ShortcutAction) {
        switch action {
        case .addProject: store.chooseProjects()
        case .importFolder: store.chooseFolder()
        case .newVirtualFolder: presentation.sheet = .folder(parentID: nil)
        case .floatingTerminal: floating.isPresented = true
        case .newTerminal: store.openTerminalInSelectedWorktree(launch: settings.agentLaunch)
        case .splitRight: store.splitSelectedTerminal(.horizontal, launch: settings.agentLaunch)
        case .splitDown: store.splitSelectedTerminal(.vertical, launch: settings.agentLaunch)
        case .revealInSidebar: store.revealSelectedTerminal()
        default: break
        }
    }

    private func close() {
        presentation.isJumping = false
    }
}
#endif
