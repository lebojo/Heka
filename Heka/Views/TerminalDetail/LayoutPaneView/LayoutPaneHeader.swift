import SwiftUI

struct LayoutPaneHeader: View {
    let content: PaneContent
    let isFocused: Bool
    let close: () -> Void

    var body: some View {
        HStack(spacing: Spacing.s) {
            Image(systemName: content.systemImage).foregroundStyle(isFocused ? Color.accentColor : Color.textSecondary)
            Text(content.title).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(isFocused ? Color.textPrimary : Color.textSecondary)
                .help(content.path ?? content.title)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: close) { Image(systemName: "xmark") }
                .buttonStyle(.borderless).help("Close This Pane")
                .accessibilityLabel("Close \(content.title)")
        }
        .font(Font.s).padding(.horizontal, Spacing.l).frame(height: Dimension.Detail.paneTitleHeight)
        .background(isFocused ? Color.focusedPaneFill : .clear)
        .contentShape(Rectangle())
    }
}
