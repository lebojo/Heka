import SwiftUI

struct EnvironmentImageField: View {
    @Binding var image: String

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text("Image").font(Font.label)
            HStack(spacing: Spacing.s) {
                TextField(ContainerSpec.defaultImage, text: $image)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                Menu("Suggestions") {
                    ForEach(EnvironmentImageSuggestion.allCases) { suggestion in
                        Button(suggestion.title) { image = suggestion.reference }
                    }
                }
                .fixedSize()
            }
            Text("Any Linux image. On first start, Heka installs Git, Bash and curl if the image doesn’t include them.")
                .font(.caption).foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
