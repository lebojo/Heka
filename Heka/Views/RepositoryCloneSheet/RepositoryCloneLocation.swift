import SwiftUI

struct RepositoryCloneLocation: View {
    @Binding var isChoosing: Bool

    let parent: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text("Location").font(Font.label)
            HStack(spacing: Spacing.s) {
                Label {
                    Text(parent?.path.abbreviatingHome ?? "")
                        .lineLimit(1).truncationMode(.middle)
                } icon: {
                    Image(systemName: "folder").foregroundStyle(Color.textSecondary)
                }
                .font(Font.callout)
                .help(parent?.path ?? "")
                .padding(.trailing, Spacing.m + Spacing.s).frame(maxWidth: .infinity, alignment: .leading)
                Button("Choose…") { isChoosing = true }
            }
        }
    }
}
