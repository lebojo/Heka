import SwiftUI

struct DictationDownloadRow: View {
    @Environment(DictationController.self) private var dictation

    let download: DictationModelDownload

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.l) {
            switch download {
            case .downloading(let identifier, let fraction):
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text("Downloading the speech model for \(Locale.current.localizedString(forIdentifier: identifier) ?? identifier)…")
                        .font(Font.label)
                    ProgressView(value: fraction)
                }
                Button("Cancel", role: .cancel) { dictation.cancelDownload() }
            case .installed:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.success).accessibilityHidden(true)
                Text("The speech model is installed. Start dictation again.")
                    .font(Font.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Dismiss") { dictation.dismiss() }
            }
        }
        .controlSize(.small)
    }
}
