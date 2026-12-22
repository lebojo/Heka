import SwiftUI

struct SessionEndedBar<Accessory: View>: View {
    let session: TerminalSession
    let accessory: Accessory
    let reopen: () -> Void

    private var reopenTitle: LocalizedStringKey {
        session.isEnvironmentUnavailable ? "Retry" : "Reopen Terminal"
    }

    var body: some View {
        if session.hasExited {
            HStack {
                Group {
                    if session.isEnvironmentUnavailable {
                        Label("Environment unavailable", systemImage: "exclamationmark.triangle")
                    } else {
                        SessionExitLabel(code: session.exitCode)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                accessory
                Button(reopenTitle, action: reopen)
            }
            .font(Font.callout).padding(Spacing.l).background(Material.bar)
        }
    }
}

extension SessionEndedBar where Accessory == EmptyView {
    init(session: TerminalSession, reopen: @escaping () -> Void) {
        self.init(session: session, accessory: EmptyView(), reopen: reopen)
    }
}
