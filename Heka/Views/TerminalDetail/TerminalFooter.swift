import SwiftUI

struct TerminalFooter: View {
    let session: TerminalSession?
    let path: String

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: "folder").foregroundStyle(Color.textSecondary)
            Text((session?.currentDirectory ?? path).abbreviatingHome)
                .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                .padding(.trailing, Spacing.xl + Spacing.xs).frame(maxWidth: .infinity, alignment: .leading)
            Text("\(ShortcutAction.newTerminal.symbols)  New Terminal   \(ShortcutAction.splitRight.symbols)  Split").foregroundStyle(Color.textSecondary)
        }
        .font(Font.s).foregroundStyle(Color.textSecondary)
        .padding(.horizontal, Spacing.xl).frame(height: Dimension.Detail.footerHeight)
    }
}
