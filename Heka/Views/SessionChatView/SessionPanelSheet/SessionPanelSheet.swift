import SwiftUI

struct SessionPanelSheet: View {
    @Environment(SessionChat.self) private var chat

    @State private var query = ""

    let panel: AgentPanel

    private var error: String? { chat.panelError ?? panel.error }

    private var inputPrompt: Binding<SessionChat.PanelPrompt?> {
        Binding {
            chat.panelPrompt?.action.input == nil ? nil : chat.panelPrompt
        } set: {
            if $0 == nil { chat.panelPrompt = nil }
        }
    }

    private var isConfirming: Binding<Bool> {
        Binding {
            chat.panelPrompt != nil && chat.panelPrompt?.action.input == nil
        } set: {
            if !$0 { chat.panelPrompt = nil }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            SessionPanelHeader(panel: panel)
            if panel.isSearchable {
                SearchField(text: $query, prompt: "Filter")
                    .padding([.horizontal, .bottom])
            }
            Divider()
            if let error {
                SessionPanelError(text: error)
            }
            SessionPanelContent(panel: panel, sections: panel.sections(matching: query), query: query)
        }
        .previewSheetFrame(.text)
        .sheet(item: inputPrompt) { prompt in
            SessionPanelInputSheet(prompt: prompt)
        }
        .alert(Text(verbatim: chat.panelPrompt?.action.title ?? ""), isPresented: isConfirming, presenting: chat.panelPrompt) { prompt in
            SessionPanelConfirmButtons(action: prompt.action)
        } message: { prompt in
            Text(verbatim: prompt.action.confirmation ?? "")
        }
    }
}
