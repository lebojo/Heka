import SwiftUI

struct SidebarWorkInProgressRow: View {
    let row: WorkInProgressRow

    var body: some View {
        Group {
            switch row {
            case .status(let status, let count):
                SidebarStatusHeader(status: status, count: count)
            case .project(let name, _, _, let divided):
                SidebarProjectGroupHeader(name: name, divided: divided)
            case .terminal(let item):
                SidebarWorkInProgressItemRow(item: item)
            }
        }
        .selectionDisabled()
    }
}
