import SwiftUI

struct TruncatedFileNotice: View {
    var body: some View {
        Label("Only the first 128 KB of this file is shown. Open it in its app to see or edit all of it.", systemImage: "scissors")
            .font(.callout).foregroundStyle(Color.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal).padding(.vertical, Spacing.xs)
    }
}
