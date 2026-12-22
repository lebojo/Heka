import AppKit
import Observation

@MainActor @Observable final class FloatingTerminalStore {
    private static let mainStateKey = "floatingTerminal.state"

    private static func stateKey(for environmentID: UUID) -> String {
        environmentID == HekaEnvironment.mainID ? mainStateKey : mainStateKey + "." + environmentID.uuidString
    }

    private(set) var state: FloatingTerminal {
        didSet { if !state.hasSameLayout(as: oldValue) { persist() } }
    }
    var isPresented = false {
        didSet { if !isPresented { persist() } }
    }
    private(set) var environmentID = HekaEnvironment.mainID
    private let sessions: TerminalSessions
    @ObservationIgnored private var homePath = FloatingTerminalStore.hostHomePath
    @ObservationIgnored private weak var window: NSWindow?
    @ObservationIgnored private let defaults: UserDefaults

    init(sessions: TerminalSessions, defaults: UserDefaults = .standard) {
        self.sessions = sessions
        self.defaults = defaults
        state = Self.savedState(in: defaults, key: Self.mainStateKey)
    }

    func activate(environmentID: UUID, home: String) {
        guard environmentID != self.environmentID || home != homePath else { return }
        persist()
        self.environmentID = environmentID
        homePath = home
        state = Self.savedState(in: defaults, key: Self.stateKey(for: environmentID))
        if isPresented { prepare() }
    }

    func adoptTabs(of workspaces: [HekaWorkspace]) {
        for workspace in workspaces where !workspace.isDefault {
            let key = Self.stateKey(for: workspace.id)
            guard defaults.data(forKey: key) != nil else { continue }
            let tabs = Self.savedState(in: defaults, key: key)
            if workspace.environmentID == environmentID {
                state.append(tabs)
            } else {
                var saved = Self.savedState(in: defaults, key: Self.stateKey(for: workspace.environmentID))
                saved.append(tabs)
                save(saved, for: workspace.environmentID)
            }
            defaults.removeObject(forKey: key)
        }
    }

    func forgetEnvironment(_ id: UUID, workspaces: [UUID]) {
        sessions.closeFloatingTerminals(in: id)
        if environmentID == id {
            environmentID = HekaEnvironment.mainID
            homePath = Self.hostHomePath
            state = Self.savedState(in: defaults, key: Self.mainStateKey)
            isPresented = false
        }
        for id in Set(workspaces + [id]) { defaults.removeObject(forKey: Self.stateKey(for: id)) }
    }

    var isKey: Bool { window?.isKeyWindow == true }

    func attach(_ window: NSWindow?) {
        self.window = window
    }

    func prepare() {
        if state.isEmpty { openTab() }
    }

    func session(_ id: UUID) -> TerminalSession? { sessions.session(id) }

    func directory(of id: UUID) -> String {
        session(id)?.currentDirectory ?? state.pane(id)?.path ?? homePath
    }

    func title(of id: UUID) -> String {
        let directory = directory(of: id)
        return directory == homePath ? "~" : URL(filePath: directory, directoryHint: .isDirectory).lastPathComponent
    }

    func startSession(_ id: UUID) {
        guard let pane = state.pane(id) else { return }
        sessions.start(TerminalContext(floating: FloatingTerminal.Pane(id: pane.id, path: existing(pane.path)), environmentID: environmentID))
    }

    func openTab() {
        state.addTab(path: existing(state.focusedID.map(directory) ?? homePath))
    }

    func split(_ axis: SplitAxis) {
        guard let focusedID = state.focusedID else { return openTab() }
        state.split(focusedID, axis: axis, path: existing(directory(of: focusedID)))
    }

    func focus(_ id: UUID) {
        guard state.focusedID != id else { return }
        state.focus(id)
    }

    func select(_ tab: FloatingTerminal.Tab) {
        state.select(tab)
    }

    func selectTab(at index: Int) {
        state.selectTab(at: index)
    }

    func selectTab(offset: Int) {
        state.selectTab(offset: offset)
    }

    func reopen(_ id: UUID) {
        sessions.close(id)
        startSession(id)
    }

    func close(_ id: UUID) {
        sessions.close(id)
        state.close(id)
        if state.isEmpty { isPresented = false }
    }

    func close(_ tab: FloatingTerminal.Tab) {
        for id in tab.layout.terminalIDs { close(id) }
    }

    func closeFocused() {
        if let focusedID = state.focusedID { close(focusedID) } else { isPresented = false }
    }

    func persist() {
        save(state, for: environmentID)
    }

    private func save(_ state: FloatingTerminal, for environmentID: UUID) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: Self.stateKey(for: environmentID))
    }

    private static let hostHomePath = FileManager.default.homeDirectoryForCurrentUser.path

    static func savedPaneIDs(in defaults: UserDefaults = .standard) -> Set<UUID> {
        defaults.dictionaryRepresentation().filter { $0.key.hasPrefix(mainStateKey) }.values.reduce(into: Set<UUID>()) { ids, value in
            guard let data = value as? Data, let state = try? JSONDecoder().decode(FloatingTerminal.self, from: data) else { return }
            ids.formUnion(state.panes.map(\.id))
        }
    }

    private static func savedState(in defaults: UserDefaults, key: String) -> FloatingTerminal {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(FloatingTerminal.self, from: $0) } ?? FloatingTerminal()
    }

    private func existing(_ path: String) -> String {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue ? path : homePath
    }
}
