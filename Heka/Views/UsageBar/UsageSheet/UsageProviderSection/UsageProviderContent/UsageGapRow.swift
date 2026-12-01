import SwiftUI

struct UsageGapRow: View {
    let gap: UsageGap

    var body: some View {
        Label(gap.message, systemImage: "info.circle")
            .font(.caption).foregroundStyle(Color.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
