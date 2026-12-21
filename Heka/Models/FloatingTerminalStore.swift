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
    private(set) var workspaceID = HekaEnvironment.mainID
    private let sessions: TerminalSessions
    @ObservationIgnored private var homePath = FloatingTerminalStore.hostHomePath
    @ObservationIgnored private weak var window: NSWindow?
    @ObservationIgnored private let defaults: UserDefaults

    init(sessions: TerminalSessions, defaults: UserDefaults = .standard) {
        self.sessions = sessions
        self.defaults = defaults
        state = Self.savedState(in: defaults, key: Self.mainStateKey)
    }

    func activate(workspaceID: UUID, environmentID: UUID, home: String) {
        guard workspaceID != self.workspaceID || environmentID != self.environmentID || home != homePath else { return }
        persist()
        self.workspaceID = workspaceID
        self.environmentID = environmentID
        homePath = home
        state = Self.savedState(in: defaults, key: Self.stateKey(for: workspaceID))
        if isPresented { prepare() }
    }

    func forgetEnvironment(_ id: UUID, workspaces: [UUID]) {
        sessions.closeFloatingTerminals(in: id)
        for workspace in Set(workspaces + [id]) { forgetSavedState(of: workspace) }
    }

    func terminalCount(ofWorkspace id: UUID) -> Int {
        (workspaceID == id ? state : Self.savedState(in: defaults, key: Self.stateKey(for: id))).panes.count
    }

    func forgetWorkspace(_ id: UUID) {
        let saved = workspaceID == id ? state : Self.savedState(in: defaults, key: Self.stateKey(for: id))
        for pane in saved.panes { sessions.close(pane.id) }
        forgetSavedState(of: id)
    }

    private func forgetSavedState(of id: UUID) {
        if workspaceID == id {
            environmentID = HekaEnvironment.mainID
            workspaceID = HekaEnvironment.mainID
            homePath = Self.hostHomePath
            state = Self.savedState(in: defaults, key: Self.mainStateKey)
            isPresented = false
        }
        defaults.removeObject(forKey: Self.stateKey(for: id))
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
        sessions.start(TerminalContext(floating: FloatingTerminal.Pane(id: pane.id, path: existing(pane.path)), environmentID: environmentID, workspaceID: workspaceID))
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
        guard let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: Self.stateKey(for: workspaceID))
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
