import SwiftUI

struct SidebarTerminalBlockRow: View {
    @Environment(\.previewedCollapsed) private var previewedCollapsed
    @Environment(SidebarStore.self) private var store
    @Environment(WindowSelection.self) private var window

    let block: SidebarTerminalBlock

    private var subagents: [Subagent] {
        block.terminalIDs.flatMap { store.terminalSummary($0)?.subagents ?? [] }
            .filter { $0.isVisible || $0.id == window.id }
    }

    var body: some View {
        let subagents = subagents
        if subagents.isEmpty {
            SidebarTerminalBlockLabel(block: block)
        } else {
            DisclosureGroup(isExpanded: Bindable(store)[expanded: block.id, previewing: previewedCollapsed]) {
                ForEach(subagents) { subagent in
                    SidebarSubagentRow(subagent: subagent)
                }
            } label: {
                SidebarTerminalBlockLabel(block: block)
            }
        }
    }
}
