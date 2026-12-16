import SwiftUI

struct BrowserToolbar: View {
    @State private var text = ""

    @FocusState private var isEditing: Bool

    let page: BrowserPage
    let address: String
    let worktreeID: UUID

    private var shownAddress: String { page.url?.absoluteString ?? address }

    private var designMode: Binding<Bool> {
        Binding(get: { page.isDesignMode }, set: { page.setDesignMode($0) })
    }

    private var selectionShown: Binding<Bool> {
        Binding(get: { page.selection != nil }, set: { if !$0 { page.selection = nil } })
    }

    private var reloadTitle: LocalizedStringKey { page.isLoading ? "Stop Loading" : "Reload" }

    var body: some View {
        HStack(spacing: Spacing.s) {
            Button { page.goBack() } label: { Image(systemName: "chevron.left") }
                .disabled(!page.canGoBack).help("Back").accessibilityLabel("Back")
            Button { page.goForward() } label: { Image(systemName: "chevron.right") }
                .disabled(!page.canGoForward).help("Forward").accessibilityLabel("Forward")
            Button { if page.isLoading { page.stop() } else { page.reload() } } label: { Image(systemName: page.isLoading ? "xmark" : "arrow.clockwise") }
                .disabled(!page.isLive).help(reloadTitle).accessibilityLabel(reloadTitle)
            TextField("Address", text: $text, prompt: Text("localhost:3000"))
                .textFieldStyle(.roundedBorder).focused($isEditing).onSubmit { page.open(text) }
                .autocorrectionDisabled()
            if let status = page.httpStatus { Text("HTTP \(status)").font(Font.s).foregroundStyle(Color.textSecondary) }
            Toggle(isOn: designMode) { Image(systemName: "cursorarrow.rays") }
                .toggleStyle(.button).disabled(!page.isLive).help("Design Mode: click an element to copy it or send it to your agent")
                .accessibilityLabel("Design Mode")
                .popover(isPresented: selectionShown) {
                    if let selection = page.selection { DesignSelectionPopover(page: page, selection: selection, worktreeID: worktreeID) }
                }
            if page.activeDownloads > 0 {
                Button { page.cancelDownloads() } label: { Image(systemName: "arrow.down.circle.dotted") }
                    .help("Cancel Download").accessibilityLabel("Cancel Download")
            }
            Button { page.copyURL() } label: { Image(systemName: "doc.on.doc") }
                .disabled(shownAddress.isEmpty).help("Copy URL").accessibilityLabel("Copy URL")
            Button { page.openInDefaultBrowser() } label: { Image(systemName: "safari") }
                .disabled(shownAddress.isEmpty).help("Open in Default Browser").accessibilityLabel("Open in Default Browser")
        }
        .buttonStyle(.borderless).font(Font.s).padding(.horizontal, Spacing.m).frame(height: Dimension.Detail.paneTitleHeight + Spacing.m)
        .overlay(alignment: .bottom) {
            if page.isLoading { ProgressView(value: page.progress).progressViewStyle(.linear).controlSize(.mini) }
        }
        .task(id: shownAddress) { if !isEditing { text = shownAddress } }
        .onChange(of: isEditing) { if !isEditing { text = shownAddress } }
    }
}
