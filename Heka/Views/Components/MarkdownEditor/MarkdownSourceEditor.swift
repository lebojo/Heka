import SwiftUI

struct MarkdownSourceEditor: View {
    @Binding var text: String

    var body: some View {
        TextEditor(text: $text)
            .font(.code)
            .scrollContentBackground(.hidden)
            .autocorrectionDisabled()
            .padding(Spacing.m)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
