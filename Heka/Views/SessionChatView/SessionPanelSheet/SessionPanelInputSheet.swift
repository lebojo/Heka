import SwiftUI

struct SessionPanelInputSheet: View {
    @Environment(SessionChat.self) private var chat

    let prompt: SessionChat.PanelPrompt

    private var input: AgentPanel.Input { prompt.action.input ?? AgentPanel.Input(title: prompt.action.title) }

    var body: some View {
        @Bindable var chat = chat
        VStack(alignment: .leading, spacing: Spacing.l) {
            Text(verbatim: input.title).font(Font.sheetTitle)
            if let confirmation = prompt.action.confirmation {
                Text(verbatim: confirmation).font(Font.callout).foregroundStyle(Color.textSecondary)
            }
            if input.isMultiline {
                TextEditor(text: $chat.panelInput)
                    .font(Font.code)
                    .frame(minHeight: Dimension.PanelInput.editorMinHeight)
                    .overlay {
                        RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Color.textTertiary.opacity(0.4), lineWidth: Stroke.hairline)
                    }
            } else {
                TextField(text: $chat.panelInput, prompt: Text(verbatim: input.placeholder)) { Text(verbatim: input.title) }
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { chat.confirmPanelPrompt() }
            }
            HStack {
                Button("Cancel", role: .cancel) { chat.panelPrompt = nil }
                    .keyboardShortcut(.cancelAction)
                Button(role: prompt.action.buttonRole) { chat.confirmPanelPrompt() } label: { Text(verbatim: prompt.action.title) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(Spacing.xl)
        .frame(minWidth: Dimension.PanelInput.minWidth)
    }
}
