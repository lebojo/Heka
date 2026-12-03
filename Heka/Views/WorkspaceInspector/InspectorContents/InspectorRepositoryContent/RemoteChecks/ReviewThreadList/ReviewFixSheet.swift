#if os(macOS)
import SwiftUI

struct ReviewFixSheet: View {
    @Environment(InstalledAgents.self) private var installedAgents
    @Environment(\.inspectedWorktree) private var worktree
    @Environment(ReviewSession.self) private var review

    @Binding var draft: ReviewFixDraft

    let source: any InspectorSource

    private var agents: [ConversationAgent] {
        let installed = installedAgents.agents.isEmpty ? ConversationAgent.allCases : installedAgents.agents
        return installed.contains(draft.agent) ? installed : [draft.agent] + installed
    }

    private var canSend: Bool {
        worktree != nil && !draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            Label("Fix Review Comments", systemImage: "wand.and.sparkles").font(.sheetTitle)
            Text("The agent receives each selected comment with its file and line. Edit the prompt before sending it, or change its default text in Settings → Prompts.")
                .font(.callout).foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Picker("Agent", selection: $draft.agent) {
                ForEach(agents) { agent in Text(agent.title).tag(agent) }
            }
            .fixedSize()
            TextEditor(text: $draft.prompt)
                .font(.code)
                .frame(minHeight: Dimension.ReviewFixSheet.promptHeight)
                .overlay { RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Color.textTertiary.opacity(0.4), lineWidth: Stroke.hairline) }
            HStack {
                Text("\(draft.count) comments selected")
                    .font(.caption).monospacedDigit().foregroundStyle(Color.textSecondary)
                Spacer()
                Button("Cancel") { review.fix = nil }.keyboardShortcut(.cancelAction)
                Button("Send to \(draft.agent.title)", action: send)
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(!canSend)
            }
        }
        .padding(Spacing.xxl)
        .frame(width: Dimension.ReviewFixSheet.width)
    }

    private func send() {
        guard let worktree else { return }
        source.runAgent(.reviewFix(prompt: draft.prompt, agent: draft.agent), name: String(localized: "Review Fixes"), in: worktree)
        review.selection.removeAll()
        review.fix = nil
    }
}
#endif
