import SwiftUI

struct ErrorMessage: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Font.callout).foregroundStyle(Color.danger)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }
}
