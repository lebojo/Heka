import SwiftUI

struct BrowserPaneView: View {
    @Environment(\.workspaceVisible) private var workspaceVisible

    let store: WorkspaceStore
    let pane: LayoutPane
    let browser: BrowserPane
    let worktreeID: UUID

    private var page: BrowserPage { BrowserPages.shared.page(for: pane.id) }

    var body: some View {
        VStack(spacing: 0) {
            BrowserToolbar(page: page, address: browser.url, worktreeID: worktreeID)
            Divider()
            BrowserContent(page: page, address: browser.url)
        }
        .onExitCommand { page.setDesignMode(false) }
        .task(id: workspaceVisible) {
            guard workspaceVisible else { return }
            let paneID = pane.id
            let store = store
            page.persist = { [weak store] url in store?.setBrowserURL(url.absoluteString, ofPane: paneID) }
            page.paneExists = { [weak store] in store?.pane(paneID) != nil }
            page.show(address: browser.url)
            await Task.waitUntilCancelled()
            page.hide()
            if store.pane(paneID) == nil { BrowserPages.shared.remove(paneID) }
        }
    }
}
