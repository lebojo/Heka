#if os(macOS)
import Foundation

extension WorkspaceStore {
    func convertFolderToWorkspace(_ id: UUID, environments: EnvironmentStore, slide: WorkspaceSlide, floating: FloatingTerminalStore, undoManager: UndoManager?) {
        guard let folder = folders.first(where: { $0.id == id }), folder.sourcePath == nil else { return }
        let workspace = HekaWorkspace(name: folder.name, symbol: folder.symbol, tint: folder.tint, environmentID: folder.environment)
        do { try environments.add(workspace) }
        catch {
            errorMessage = error.localizedDescription
            return
        }
        guard let conversion = convertFolder(folder, into: workspace) else {
            try? environments.removeWorkspace(workspace.id)
            return
        }
        slide.go(to: workspace.id, in: environments)
        undoManager?.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated { store.undo(conversion, environments: environments, floating: floating) }
        }
        undoManager?.setActionName(String(localized: "Convert to Workspace"))
    }

    private func undo(_ conversion: FolderConversion, environments: EnvironmentStore, floating: FloatingTerminalStore) {
        let selections = everyWindow.map { (window: $0, id: $0.selection.id, terminal: $0.persistedSelection) }
        if environments.activeWorkspaceID == conversion.workspace.id, environments.workspace(conversion.previousWorkspaceID) != nil {
            environments.activeWorkspaceID = conversion.previousWorkspaceID
            switchEnvironment(to: conversion.previousWorkspaceID)
        }
        revertFolderConversion(conversion)
        if (try? environments.removeWorkspace(conversion.workspace.id)) != nil { floating.forgetWorkspace(conversion.workspace.id) }
        if !environments.isReadOnly { releaseUnknownWorkspaces(known: Set(environments.workspaces.map(\.id))) }
        for selected in selections where context(for: selected.terminal)?.workspaceID == activeWorkspaceID {
            selected.window.selection.id = selected.id
        }
    }
}
#endif
