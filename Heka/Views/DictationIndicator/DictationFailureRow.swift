import SwiftUI

struct DictationFailureRow: View {
    @Environment(DictationController.self) private var dictation

    let failure: DictationFailure

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.l) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.warning).accessibilityHidden(true)
            Text(failure.message)
                .font(Font.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
            switch failure.recovery {
            case .openMicrophoneSettings:
                Button("Open System Settings") { DictationPermissions.openMicrophoneSettings() }
            case .openSpeechSettings:
                Button("Open System Settings") { DictationPermissions.openSpeechSettings() }
            case .downloadModel(let identifier):
                Button("Download") { dictation.downloadModel(for: identifier) }
            case .none:
                EmptyView()
            }
            if failure != .noTarget, dictation.target != nil {
                Button("Try Again") { dictation.start(in: dictation.target, window: dictation.windowID) }
            }
            Button("Dismiss") { dictation.dismiss() }
        }
        .controlSize(.small)
    }
}
