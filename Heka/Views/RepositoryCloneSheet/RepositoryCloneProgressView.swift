import SwiftUI

struct RepositoryCloneProgressView: View {
    let progress: RepositoryCloneProgress?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            ProgressView(value: progress?.fraction)
                .progressViewStyle(.linear)
            HStack {
                Text(progress?.phase.title ?? String(localized: "Connecting…"))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let progress {
                    Text("\(progress.percent)%").monospacedDigit()
                }
            }
            .font(Font.caption).foregroundStyle(Color.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}
