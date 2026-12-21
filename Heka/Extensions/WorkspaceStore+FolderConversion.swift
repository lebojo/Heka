#if os(macOS)
import Foundation

extension WorkspaceStore {
    func convertFolderToWorkspace(_ id: UUID, environments: EnvironmentStore, slide: WorkspaceSlide, undoManager: UndoManager?) {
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
            MainActor.assumeIsolated { store.undo(conversion, environments: environments) }
        }
        undoManager?.setActionName(String(localized: "Convert to Workspace"))
    }

    private func undo(_ conversion: FolderConversion, environments: EnvironmentStore) {
        if environments.activeWorkspaceID == conversion.workspace.id, environments.workspace(conversion.previousWorkspaceID) != nil {
            environments.activeWorkspaceID = conversion.previousWorkspaceID
            switchEnvironment(to: conversion.previousWorkspaceID)
        }
        revertFolderConversion(conversion)
        try? environments.removeWorkspace(conversion.workspace.id)
    }
}
#endif
