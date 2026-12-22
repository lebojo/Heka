import SwiftUI

struct SessionSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    let content: Content

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(verbatim: title).font(.headline).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding()
            Divider()
            ScrollView {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .background(Color.surface)
        }
        .previewSheetFrame(.text)
    }
}
