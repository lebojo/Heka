import AppKit
import SwiftUI

struct DesignSelectionPopover: View {
    @AppStorage("sessionDisplayMode") private var displayMode: SessionDisplayMode = .terminal

    @Environment(WorkspaceStore.self) private var store
    @Environment(ChatDrafts.self) private var drafts

    @State private var failure: String?

    let page: BrowserPage
    let selection: DesignSelection
    let worktreeID: UUID

    private var target: TerminalContext? {
        store.selectedContext.flatMap { $0.worktree.id == worktreeID ? $0 : nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text("<\(selection.tag)>").font(Font.m).fontWeight(.medium)
            Text(selection.selector).font(.system(.caption, design: .monospaced)).textSelection(.enabled).lineLimit(3)
            ScrollView {
                Text(selection.html).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 110).background(Color.textSecondary.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.s))
            if selection.isHTMLTruncated {
                Text("The HTML was cut at \(DesignSelection.maximumHTMLCharacters) characters.").font(Font.s).foregroundStyle(Color.textSecondary)
            }
            Grid(alignment: .leading, horizontalSpacing: Spacing.m, verticalSpacing: Spacing.xxs) {
                ForEach(selection.styles, id: \.name) { style in
                    GridRow {
                        Text(style.name).foregroundStyle(Color.textSecondary)
                        Text(style.value).textSelection(.enabled).lineLimit(1)
                    }
                }
            }
            .font(.system(.caption, design: .monospaced))
            if let failure { Text(failure).font(Font.s).foregroundStyle(.red) }
            HStack {
                Button("Copy", action: copy)
                Button("Send to Agent") { Task { await send() } }.buttonStyle(.borderedProminent)
            }
        }
        .padding().frame(width: 380)
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(selection.agentBlock, forType: .string)
        page.notice = String(localized: "Copied the element’s selector, HTML and styles.")
        page.selection = nil
    }

    private func send() async {
        guard let target, let session = store.sessions.session(target.terminal.id) else {
            failure = String(localized: "Select a terminal of this worktree first: the element is sent to the selected terminal.")
            return
        }
        let block = selection.agentBlock
        do {
            if displayMode == .chat, session.hasChatAgent {
                let current = drafts[terminal: target.terminal.id].text
                drafts[terminal: target.terminal.id].text = current.isEmpty ? block : current + "\n\n" + block
            } else {
                guard !session.isShellInForeground, session.acceptsBracketedPaste else {
                    failure = String(localized: "This terminal is a plain shell: the page’s text could run as commands. Use Copy, or start an agent in the terminal.")
                    return
                }
                try await session.type(block, submitting: false, from: .local)
            }
            page.notice = String(localized: "Added the element to “\(target.terminal.name)”. Review it, then press Return to send.")
            page.selection = nil
        } catch { failure = error.localizedDescription }
    }
}
