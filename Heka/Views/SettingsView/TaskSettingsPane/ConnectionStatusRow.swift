#if os(macOS)
import SwiftUI

struct ConnectionStatusRow: View {
    let status: ConnectionStatus

    var body: some View {
        switch status {
        case .idle:
            EmptyView()
        case .testing:
            Label { Text("Testing the connection…") } icon: { ProgressView().controlSize(.small) }
                .font(Font.callout).foregroundStyle(Color.textSecondary)
        case .connected(let name):
            Label(name.isEmpty ? String(localized: "Connected.") : String(localized: "Connected as \(name)."), systemImage: "checkmark.circle")
                .font(Font.callout).foregroundStyle(Color.textSecondary)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .font(Font.callout).foregroundStyle(Color.danger).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
#endif
