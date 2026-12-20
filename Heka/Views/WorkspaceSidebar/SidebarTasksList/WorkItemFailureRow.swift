#if os(macOS)
import SwiftUI

struct WorkItemFailureRow: View {
    let error: WorkItemError

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(error.message)
                .font(Font.callout)
                .foregroundStyle(error.isMuted ? Color.textSecondary : Color.danger)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }
}
#endif
