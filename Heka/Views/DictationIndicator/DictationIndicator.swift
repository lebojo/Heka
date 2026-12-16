import SwiftUI

struct DictationIndicator: View {
    @Environment(DictationController.self) private var dictation

    var body: some View {
        if dictation.isVisible {
            Group {
                if let download = dictation.download {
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
