import SwiftUI

struct CoordinationTaskRow: View {
    @Environment(WorkspaceStore.self) private var store

    @State private var note = ""
    @State private var error: String?

    let task: CoordinationTask
    let dependencies: [String]

    private var assignee: String? {
        task.assignee.map { store.context(for: $0)?.terminal.name ?? String(localized: "Closed terminal") }
    }

    private var isAwaitingDecision: Bool { task.isGate && task.ready == true }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(spacing: Spacing.s) {
                CoordinationTaskStatus(task: task)
                Text(task.title).font(Font.label).lineLimit(2)
                if task.isGate { Text("Decision").font(Font.caption).foregroundStyle(Color.warning) }
            }
            if let assignee { Text("Assigned to \(assignee)").font(Font.caption).foregroundStyle(Color.textSecondary) }
            if !dependencies.isEmpty {
                Text("After \(dependencies.formatted())").font(Font.caption).foregroundStyle(Color.textSecondary)
            }
            if let note = task.note { Text(note).font(Font.caption).foregroundStyle(Color.textSecondary).textSelection(.enabled) }
            if isAwaitingDecision {
                HStack(spacing: Spacing.m) {
                    TextField("Note for the agent (optional)", text: $note).textFieldStyle(.roundedBorder)
                    Button("Reject", role: .destructive) { decide(false) }
                    Button("Approve") { decide(true) }.buttonStyle(.borderedProminent)
                }
            }
            if let error { ErrorMessage(text: error) }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isAwaitingDecision ? Color.warning.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: Radius.m))
    }

    private func decide(_ approved: Bool) {
        do {
            try store.coordination.mutate { try $0.decideGate(task.id, approved: approved, note: note) }
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}
