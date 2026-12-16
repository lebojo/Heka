#if os(macOS)
import SwiftUI

struct ReviewFixSheet: View {
    @Environment(InstalledAgents.self) private var installedAgents
    @Environment(\.inspectedWorktree) private var worktree

    @State private var error: String?
    @State private var isSending = false

    @Binding var draft: ReviewFixDraft

    let source: any InspectorSource
    let stopPreparing: () -> Void
    let onSent: () -> Void
    let onClose: () -> Void

    private var choices: [AgentChoice] {
        let installed = installedAgents.agents.isEmpty ? ConversationAgent.allCases : installedAgents.agents
        return draft.launch.choices(among: installed, generic: installedAgents.generic)
    }

    private var running: RunningAgent? {
        worktree.flatMap { source.runningAgent(in: $0) }
    }

    private var sendsToRunningAgent: Bool {
        draft.destination == .runningAgent && running != nil
    }

    private var title: LocalizedStringKey {
        switch draft.kind {
        case .comments: "Fix Review Comments"
        case .notes: "Send Diff Notes"
        case .checks: "Fix Failing Checks"
        }
    }

    private var explanation: LocalizedStringKey {
        switch draft.kind {
        case .comments: "The agent receives each selected comment with its file and line. Edit the prompt before sending it, or change its default text in Settings → Prompts."
        case .notes: "The agent receives each note with its file, line and the diff lines it is about. Edit the prompt before sending it, or change its default text in Settings → Prompts."
        case .checks: "The agent receives each failing check with its name, workflow, commit, URL and the end of its log. Edit the prompt before sending it, or change its default text in Settings → Prompts."
        }
    }

    private var canSend: Bool {
        worktree != nil && !isSending && !draft.isPreparing && !draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var sendTitle: LocalizedStringKey {
        if let running, sendsToRunningAgent { "Send to \(running.title)" } else { "Send to \(draft.launch.title)" }
    }

    private var count: LocalizedStringKey {
        switch draft.kind {
        case .comments: "\(draft.count) comments selected"
        case .notes: "\(draft.count) notes"
        case .checks: "\(draft.count) failing checks"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            Label(title, systemImage: "wand.and.sparkles").font(.sheetTitle)
            Text(explanation)
                .font(.callout).foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if draft.kind == .notes {
                Picker("Send to", selection: $draft.destination) {
                    if let running { Text("\(running.title) in “\(running.terminalName)”").tag(ReviewFixDraft.Destination.runningAgent) }
                    Text("A new agent in a new terminal").tag(ReviewFixDraft.Destination.newTerminal)
                }
                if running == nil {
                    Text("No agent is running in the selected terminal of this worktree, so the notes go to a new terminal.")
                        .font(.caption).foregroundStyle(Color.textSecondary)
                } else if sendsToRunningAgent, running?.isBusy == true {
                    Label("The agent is busy. It receives the notes in its conversation as soon as it accepts a message.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(Color.warning)
                }
            }
            if !sendsToRunningAgent {
                Picker("Agent", selection: Binding(get: { draft.launch.choiceID },
                                                   set: { draft.launch.choose($0, among: installedAgents.generic) })) {
                    ForEach(choices) { choice in Text(choice.title).tag(choice.id) }
                }
                .fixedSize()
            }
            if draft.isPreparing {
                HStack(spacing: Spacing.s) {
                    ProgressView().controlSize(.small)
                    Text("Fetching the failing logs…").font(.callout).foregroundStyle(Color.textSecondary)
                    Button("Stop", action: stopPreparing).controlSize(.small)
                }
            }
            TextEditor(text: $draft.prompt)
                .font(.code)
                .disabled(draft.isPreparing)
                .frame(minHeight: Dimension.ReviewFixSheet.promptHeight)
                .overlay { RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Color.textTertiary.opacity(0.4), lineWidth: Stroke.hairline) }
            ForEach(draft.notices, id: \.self) { notice in
                Label(notice, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Color.warning)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if let error {
                Label(error, systemImage: "xmark.octagon")
                    .font(.caption).foregroundStyle(Color.danger)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            HStack {
                Text(count).font(.caption).monospacedDigit().foregroundStyle(Color.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isSending { ProgressView().controlSize(.small) }
                Button("Cancel", action: onClose).keyboardShortcut(.cancelAction).disabled(isSending)
                Button(sendTitle, action: send)
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(!canSend)
            }
        }
        .padding(Spacing.xxl)
        .frame(width: Dimension.ReviewFixSheet.width)
        .onChange(of: draft.prompt) { error = nil }
    }

    private func send() {
        guard let worktree else { return }
        let request = AgentRequest.reviewFix(prompt: draft.prompt, launch: draft.launch)
        let prompt = draft.prompt
        let name = draft.terminalName
        let target = sendsToRunningAgent ? running : nil
        error = nil
        isSending = true
        Task {
            do {
                if let target { try await source.send(prompt, to: target) }
                else { try await source.startAgent(request, name: name, in: worktree) }
                onSent()
            } catch {
                self.error = String(localized: "Nothing was sent. \(error.localizedDescription)")
                isSending = false
            }
        }
    }
}
#endif
