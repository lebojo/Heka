#if os(macOS)
import SwiftUI

struct AccountStatus: View {
    let signIn: AgentAccountStore.SignIn?
    let isSignedIn: Bool?

    var body: some View {
        switch signIn {
        case .waiting:
            HStack(spacing: Spacing.s) {
                ProgressView().controlSize(.small)
                Text("Waiting for sign-in…").font(.callout).foregroundStyle(Color.textSecondary)
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.caption).foregroundStyle(Color.warning).textSelection(.enabled)
                .frame(maxWidth: Dimension.Settings.accountMessageWidth, alignment: .trailing)
        case .signedIn, nil:
            switch isSignedIn {
            case true?: Text("Signed in").font(.callout).foregroundStyle(Color.textSecondary)
            case false?: Text("Not signed in").font(.callout).foregroundStyle(Color.warning)
            case nil: EmptyView()
            }
        }
    }
}
#endif
