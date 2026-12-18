#if os(macOS)
import SwiftUI

struct AutomationDetail: View {
    @Environment(AutomationEngine.self) private var engine
    @Environment(WorkspaceStore.self) private var workspace
    @Environment(SettingsStore.self) private var settings

    @State private var isConfirmingDeletion = false

    @Binding var editing: AutomationEditorSheet.Target?

    let automation: Automation

    private var runs: [AutomationRun] { engine.store.history(of: automation.id).reversed() }

    private var activeRun: AutomationRun? { engine.store.activeRun(of: automation.id) }

    private var project: String {
        workspace.projects.first { $0.id == automation.projectID }?.name ?? String(localized: "Removed project")
    }

    var body: some View {
        List {
            Section {
                LabeledContent("Project", value: project)
                LabeledContent("When", value: automation.trigger.title)
                LabeledContent("Agent", value: automation.agentTitle)
                if let creator = automation.createdBy {
                    LabeledContent("Created by", value: creator)
                }
                LabeledContent("Where") {
                    switch automation.workspace {
                    case .mainFolder: Text("Main folder")
                    case .newWorktree(let template): Text("New worktree: \(template)").font(.code)
                    }
                }
                Text(automation.prompt).lineLimit(6).textSelection(.enabled)
                if let waiting = activeRun?.waitingSince {
                    if settings.automationRunLimit.countsWaitingRuns {
                        Label("Waiting for your approval or answer since \(waiting.formatted(date: .omitted, time: .shortened)). Open its terminal to continue. It still counts toward the \(settings.automationRunLimit.slots) runs at once, and this automation won’t start again until it ends.", systemImage: "hand.raised.fill")
                            .foregroundStyle(Color.warning)
                    } else {
                        Label("Waiting for your approval or answer since \(waiting.formatted(date: .omitted, time: .shortened)). Open its terminal to continue. It no longer counts toward the \(settings.automationRunLimit.slots) runs at once, but this automation won’t start again until it ends.", systemImage: "hand.raised.fill")
                            .foregroundStyle(Color.warning)
                    }
                } else if let active = activeRun {
                    Label("Running since \(active.startedAt.formatted(date: .omitted, time: .shortened)). Until it ends, the next runs are skipped.", systemImage: "play.circle.fill")
                }
                Text("If a run is still going when the next one is due, the next one is skipped and recorded in the history with the reason. At most \(settings.automationRunLimit.slots) automations run at once (Settings → General). A run in a terminal ends when its agent has finished its turn or exits; closing its terminal ends it too.")
                    .font(.caption).foregroundStyle(Color.textSecondary)
                if let reason = engine.blockers[automation.id]?.reason ?? automation.progress.problem {
                    Label(reason, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.warning).textSelection(.enabled)
                }
            }
            Section("History") {
                if runs.isEmpty {
                    Text("No run yet. Use Run Now to try it.").foregroundStyle(Color.textSecondary)
                }
                ForEach(runs) { run in AutomationRunRow(run: run) }
            }
        }
        .navigationTitle(automation.name)
        .toolbar {
            Button("Run Now", systemImage: "play.fill") { engine.runNow(automation) }
                .disabled(engine.store.isReadOnly || activeRun != nil)
            Button("Edit", systemImage: "pencil") { editing = .edit(automation.id) }
                .disabled(engine.store.isReadOnly)
            Button("Delete", systemImage: "trash") { isConfirmingDeletion = true }
                .disabled(engine.store.isReadOnly)
        }
        .confirmationDialog("Delete “\(automation.name)”?", isPresented: $isConfirmingDeletion) {
            Button("Delete", role: .destructive) { engine.remove(automation.id) }
        } message: {
            Text("The automation and its history are deleted. Worktrees and terminals it created stay.")
        }
    }
}
#endif
