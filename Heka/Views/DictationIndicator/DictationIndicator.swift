import SwiftUI

struct DictationIndicator: View {
    @Environment(DictationController.self) private var dictation
    @Environment(WindowState.self) private var window
    @Environment(WorkspaceStore.self) private var store
    @Environment(FloatingTerminalStore.self) private var floating

    var inFloatingTerminal = false

    var body: some View {
        if dictation.isVisible, inFloatingTerminal == floating.isPresented, (dictation.windowID ?? store.activeWindow.id) == window.id {
            Group {
                if let download = dictation.download, !dictation.state.isActive {
                    DictationDownloadRow(download: download)
                } else if case .failed(let failure) = dictation.state {
                    DictationFailureRow(failure: failure)
                } else {
                    DictationStatusRow(state: dictation.state)
                }
            }
            .padding(Spacing.l)
            .frame(maxWidth: Dimension.Dictation.width, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Radius.l))
            .overlay { RoundedRectangle(cornerRadius: Radius.l).strokeBorder(Color.textTertiary.opacity(0.4), lineWidth: Stroke.hairline) }
            .shadow(color: Color.popupShadow, radius: Spacing.l)
            .padding(Spacing.xl)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .accessibilityElement(children: .contain)
        }
    }
}
