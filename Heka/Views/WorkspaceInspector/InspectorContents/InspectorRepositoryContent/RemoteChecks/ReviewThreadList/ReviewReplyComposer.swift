import SwiftUI

struct ReviewReplyComposer: View {
    @Environment(InspectorStore.self) private var model
    @Environment(ReviewSession.self) private var review

    let thread: ReviewThread
    let root: String
    let bases: [ComparisonBranch]
    let source: any InspectorSource

    private var phase: ReviewReplyPhase? {
        review.phases[thread.id]
    }

    private var canPost: Bool {
        review.canPost(to: thread.id) && model.remote?.changeRequest != nil
    }

    var body: some View {
        if source.canReplyToReviews {
            VStack(alignment: .leading, spacing: Spacing.s) {
                TextField("Reply", text: Bindable(review)[draft: thread.id], axis: .vertical)
                    .lineLimit(2...8)
                    .textFieldStyle(.roundedBorder)
                    .disabled(phase != nil)
                HStack(spacing: Spacing.s) {
                    if let phase {
                        ProgressView().controlSize(.small)
                        Text(phase.title).font(.caption).foregroundStyle(Color.textSecondary).lineLimit(1)
                            .padding(.trailing, Spacing.s + Spacing.xs).frame(maxWidth: .infinity, alignment: .leading)
                        if phase == .drafting { Button("Stop") { review.stopDrafting(thread.id) } }
                    } else {
                        if source.canDraftReplies {
                            Button("Reply with AI", systemImage: "sparkles", action: draft)
                                .help("Draft a reply with the default agent from the comment, its thread and the diff. You can edit it before posting.")
                        }
                        Spacer(minLength: Spacing.xs)
                    }
                    Button("Reply", action: post)
                        .buttonStyle(.borderedProminent)
                        .disabled(!canPost)
                }
                .controlSize(.small)
                if let error = review.errors[thread.id] {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(Color.danger)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
        } else {
            Label("Reply to comments from Heka on the Mac.", systemImage: "desktopcomputer")
                .font(.caption).foregroundStyle(Color.textSecondary)
        }
    }

    private func draft() {
        review.draftReply(to: thread.id) { [thread, bases, root, source] in
            let diff = await Self.diff(of: thread, against: bases, at: root, source: source)
            return try await source.draftReply(ReviewPrompt.reply(to: thread, diff: diff), at: root)
        }
    }

    private func post() {
        guard let remote = model.remote else { return }
        review.postReply(to: thread.id) { [model, thread, root, source] body in
            try await source.reply(body, to: thread, in: remote, at: root)
            model.reload(remote: true)
        }
    }

    private static func diff(of thread: ReviewThread, against bases: [ComparisonBranch], at root: String, source: any InspectorSource) async -> String? {
        guard let change = thread.change else { return nil }
        for base in bases {
            if let diff = try? await source.diff(change, in: .branch(base), at: root) {
                return diff.sections.map(\.patch).joined(separator: "\n")
            }
        }
        return nil
    }
}
