import SwiftUI

struct EnvironmentOperationProgress: View {
    let operation: EnvironmentOperation

    var body: some View {
        if let error = operation.error {
            ErrorMessage(text: error)
        } else {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                ProgressView()
                    .progressViewStyle(.linear)
                Text(operation.phase.title)
                    .font(.caption).foregroundStyle(Color.textSecondary)
                if let line = operation.phase.progressLine {
                    Text(line)
                        .font(Font.captionMono).foregroundStyle(Color.textSecondary)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}
