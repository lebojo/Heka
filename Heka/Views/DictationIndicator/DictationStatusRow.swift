import SwiftUI

struct DictationStatusRow: View {
    @Environment(DictationController.self) private var dictation

    let state: DictationState

    private var title: LocalizedStringKey {
        switch state {
        case .preparing: "Preparing the microphone…"
        case .finishing: "Finishing…"
        default: "Listening… Esc cancels"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.l) {
            Image(systemName: "mic.fill").foregroundStyle(Color.danger).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text(title).font(Font.label)
                if state == .listening { DictationLevelMeter() }
                Text(dictation.transcript.live)
                    .font(Font.chatInput).foregroundStyle(Color.textSecondary)
                    .lineLimit(3).truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if state == .listening {
                Button("Stop") { dictation.stop() }
            }
            Button("Cancel", role: .cancel) { dictation.cancel() }
        }
        .controlSize(.small)
    }
}
