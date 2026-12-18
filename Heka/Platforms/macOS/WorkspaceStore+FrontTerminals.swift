import AppKit

extension WorkspaceStore {
    var frontTerminals: Set<UUID> {
        guard NSApp.isActive, let key = NSApp.keyWindow, key.isWorkspace, key.isVisible, !key.isMiniaturized,
              activeWindow.isVisible, displayOwnership.displays(activeWindow.id) else { return [] }
        return displayedTerminals
    }
}
