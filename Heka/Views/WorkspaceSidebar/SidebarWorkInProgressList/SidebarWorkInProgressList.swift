import SwiftUI

struct SidebarWorkInProgressList: View {
    @Environment(WindowSelection.self) private var window

    let groups: [WorkInProgressGroup]
    let query: String

    private var rows: [WorkInProgressRow] {
        WorkInProgress.groups(groups, matching: query).flatMap(\.rows)
    }

    var body: some View {
        let rows = rows
        List(selection: Bindable(window).listSelection) {
            ForEach(rows) { row in
                SidebarWorkInProgressRow(row: row)
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if rows.isEmpty {
                Text(query.isEmpty ? "No agent is working" : "No Results")
                    .font(Font.callout).foregroundStyle(Color.textSecondary)
            }
        }
    }
}
