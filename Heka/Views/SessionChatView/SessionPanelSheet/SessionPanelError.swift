import SwiftUI

struct SessionPanelError: View {
    let text: String

    var body: some View {
        Label {
            Text(verbatim: text).textSelection(.enabled)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
        }
        .font(Font.caption)
        .foregroundStyle(Color.danger)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal)
        .padding(.vertical, Spacing.m)
    }
}
