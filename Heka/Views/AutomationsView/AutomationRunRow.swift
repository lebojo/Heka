#if os(macOS)
import SwiftUI
import AppKit

struct AutomationRunRow: View {
    @Environment(WorkspaceStore.self) private var workspace
    @Environment(\.openWindow) private var openWindow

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
                Button("Open Terminal", systemImage: "terminal") { open() }
                    .disabled(!canOpen)
                    .help(canOpen ? "Show this run’s terminal" : "The terminal of this run was closed")
            }
        }
    }

    private func open() {
        guard let id = run.terminalID else { return }
        workspace.selection = id
        openWindow(id: "workspace")
        NSApp.activate()
    }
}
#endif
