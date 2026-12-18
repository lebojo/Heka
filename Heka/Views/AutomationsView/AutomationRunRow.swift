#if os(macOS)
import SwiftUI

struct AutomationRunRow: View {
    @Environment(WorkspaceStore.self) private var workspace

    let run: AutomationRun

    private var canOpen: Bool {
        run.terminalID.map { workspace.context(for: $0) != nil } ?? false
    }

    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: run.outcome.symbol)
                .foregroundStyle(run.outcome == .failed ? Color.danger : Color.textSecondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(run.outcome.title) · \(run.startedAt.formatted(date: .abbreviated, time: .standard))")
                Text(run.cause).font(.caption).foregroundStyle(Color.textSecondary)
                if let error = run.error {
                    Text(error).font(.caption).foregroundStyle(run.outcome == .failed ? Color.danger : Color.textSecondary).textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if run.terminalID != nil {
                OpenInNewWindowButton(title: "Open Terminal", terminalID: canOpen ? run.terminalID : nil)
            }
        }
    }
}
#endif
