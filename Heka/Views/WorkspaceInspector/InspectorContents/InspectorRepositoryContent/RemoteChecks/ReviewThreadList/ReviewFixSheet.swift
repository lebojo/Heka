#if os(macOS)
import SwiftUI

struct ReviewFixSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(InstalledAgents.self) private var installedAgents
    @Environment(\.inspectedWorktree) private var worktree

    @State private var agent: ConversationAgent
    @State private var prompt: String

    @Binding var selection: Set<String>

    let count: Int
    let source: any InspectorSource

    private var agents: [ConversationAgent] {
        let installed = installedAgents.agents.isEmpty ? ConversationAgent.allCases : installedAgents.agents
        return installed.contains(agent) ? installed : [agent] + installed
    }

    private var canSend: Bool {
        worktree != nil && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            Label("Fix Review Comments", systemImage: "wand.and.sparkles").font(.sheetTitle)
            Text("The agent receives each selected comment with its file and line. Edit the prompt before sending it, or change its default text in Settings → Prompts.")
                .font(.callout).foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Picker("Agent", selection: $agent) {
                ForEach(agents) { agent in Text(agent.title).tag(agent) }
            }
            .fixedSize()
            TextEditor(text: $prompt)
                .font(.code)
                .frame(minHeight: Dimension.ReviewFixSheet.promptHeight)
                .overlay { RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Color.textTertiary.opacity(0.4), lineWidth: Stroke.hairline) }
            HStack {
                Text("\(count) comments selected")
                    .font(.caption).monospacedDigit().foregroundStyle(Color.textSecondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Send to \(agent.title)", action: send)
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(!canSend)
            }
        }
        .padding(Spacing.xxl)
        .frame(width: Dimension.ReviewFixSheet.width)
    }

    init(selection: Binding<Set<String>>, threads: [ReviewThread], template: String, agent: ConversationAgent, source: any InspectorSource) {
        _selection = selection
        _agent = State(initialValue: agent)
        _prompt = State(initialValue: ReviewPrompt.fix(threads, template: template))
        count = threads.count
        self.source = source
    }

    private func send() {
        guard let worktree else { return }
        source.runAgent(.reviewFix(prompt: prompt, agent: agent), name: String(localized: "Review Fixes"), in: worktree)
        selection.removeAll()
        dismiss()
    }
}
#endif
