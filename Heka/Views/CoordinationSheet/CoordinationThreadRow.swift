import SwiftUI

struct CoordinationThreadRow: View {
    @Environment(WorkspaceStore.self) private var store

    @State private var answer = ""
    @State private var error: String?

    let thread: CoordinationOverview.Thread

    private var pending: CoordinationMessage? { thread.pendingQuestion }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            ForEach(thread.messages) { message in
                CoordinationMessageRow(message: message)
            }
            if let pending {
                HStack(spacing: Spacing.m) {
                    TextField("Answer", text: $answer).textFieldStyle(.roundedBorder).onSubmit { reply(to: pending) }
                    Button("Send Answer") { reply(to: pending) }
                        .buttonStyle(.borderedProminent)
                        .disabled(answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            if let error { ErrorMessage(text: error) }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(pending == nil ? Color.clear : Color.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: Radius.m))
    }

    private func reply(to question: CoordinationMessage) {
        do {
            try store.coordination.mutate { try $0.reply(to: question.id, from: nil, text: answer) }
            answer = ""
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}
