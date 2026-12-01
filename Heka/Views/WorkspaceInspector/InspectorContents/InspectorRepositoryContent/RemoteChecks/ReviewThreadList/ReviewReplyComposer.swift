import SwiftUI

struct ReviewReplyComposer: View {
    @Environment(InspectorStore.self) private var model

    @State private var text = ""
    @State private var phase: ReviewReplyPhase?
    @State private var error: String?

    let thread: ReviewThread
    let root: String
    let bases: [ComparisonBranch]
    let source: any InspectorSource

    private var reply: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canPost: Bool {
        phase == nil && !reply.isEmpty && model.remote?.changeRequest != nil
    }

    var body: some View {
        if source.canWriteRepository {
            VStack(alignment: .leading, spacing: Spacing.s) {
                TextField("Reply", text: $text, axis: .vertical)
                    .lineLimit(2...8)
                    .textFieldStyle(.roundedBorder)
                    .disabled(phase != nil)
                HStack(spacing: Spacing.s) {
                    if let phase {
                        ProgressView().controlSize(.small)
                        Text(phase.title).font(.caption).foregroundStyle(Color.textSecondary).lineLimit(1)
                        Spacer(minLength: Spacing.xs)
                        if phase == .drafting { Button("Stop") { self.phase = nil } }
                    } else {
                        Button("Reply with AI", systemImage: "sparkles") { phase = .drafting }
                            .help("Draft a reply with the default agent from the comment, its thread and the diff. You can edit it before posting.")
                        Spacer(minLength: Spacing.xs)
                    }
                    Button("Reply") { phase = .posting }
                        .buttonStyle(.borderedProminent)
                        .disabled(!canPost)
                }
                .controlSize(.small)
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(Color.danger)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            .task(id: phase) { await run() }
        } else {
            Label("Reply to comments from Heka on the Mac.", systemImage: "desktopcomputer")
                .font(.caption).foregroundStyle(Color.textSecondary)
        }
    }

    private func run() async {
        guard let phase else { return }
        error = nil
        do {
            switch phase {
            case .drafting: text = try await source.draftReply(ReviewPrompt.reply(to: thread, diff: await diff()), at: root)
            case .posting: try await Task { try await post() }.value
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
        if !Task.isCancelled { self.phase = nil }
    }

    private func post() async throws {
        guard let remote = model.remote else { return }
        try await source.reply(reply, to: thread, in: remote, at: root)
        text = ""
        model.reload(remote: true)
    }

    private func diff() async -> String? {
        guard let change = thread.change else { return nil }
        for base in bases {
            if let diff = try? await source.diff(change, in: .branch(base), at: root) {
                return diff.sections.map(\.patch).joined(separator: "\n")
            }
        }
        return nil
    }
}
