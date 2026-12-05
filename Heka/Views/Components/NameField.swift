import SwiftUI

struct NameField: View {
    @FocusState private var focused: Bool

    @Binding var name: String

    let placeholder: LocalizedStringKey
    let isDuplicate: Bool
    let duplicateMessage: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text("Name").font(Font.label)
            TextField(placeholder, text: $name)
                .textFieldStyle(.roundedBorder).focused($focused)
            if isDuplicate {
                Text(duplicateMessage)
                    .font(.caption).foregroundStyle(Color.danger)
            }
        }
        .onAppear { focused = true }
    }
}
