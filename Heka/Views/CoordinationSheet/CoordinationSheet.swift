import SwiftUI

struct CoordinationSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(WorkspaceStore.self) private var store

    let terminal: UUID

    private var overview: CoordinationOverview { CoordinationOverview(store.coordination.state, terminal: terminal) }

    var body: some View {
        let overview = overview
        VStack(alignment: .leading, spacing: Spacing.xl) {
            SheetHeader(title: "Agent Coordination", systemImage: "point.3.connected.trianglepath.dotted", tint: Color.accentColor)
            if let context = store.context(for: terminal) {
                Text("Messages and tasks exchanged between “\(context.terminal.name)”, the terminals it started and you. Agents use the heka message, heka ask and heka task commands.")
                    .font(Font.callout).foregroundStyle(Color.textSecondary).fixedSize(horizontal: false, vertical: true)
                if overview.isEmpty {
                    ContentUnavailableView("Nothing yet", systemImage: "tray",
                                           description: Text("When an agent in this terminal creates tasks, sends messages or asks a question, they appear here."))
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: Spacing.xl) {
                            CoordinationChildrenSection(children: overview.children)
                            CoordinationTasksSection(tasks: overview.tasks)
                            CoordinationThreadsSection(threads: overview.threads)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else {
                ContentUnavailableView("Terminal closed", systemImage: "xmark.circle",
                                       description: Text("Its messages and tasks were removed with it."))
            }
            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(Spacing.xxl)
        .frame(width: Dimension.CoordinationSheet.width, height: Dimension.CoordinationSheet.height)
    }
}
