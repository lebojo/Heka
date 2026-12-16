import SwiftUI

struct SessionEndedBar<Accessory: View>: View {
    let session: TerminalSession
    let accessory: Accessory
    let reopen: () -> Void

    private var reopenTitle: LocalizedStringKey {
        session.disconnectedHost != nil ? "Reconnect" : session.isEnvironmentUnavailable ? "Retry" : "Reopen Terminal"
    }

    var body: some View {
        if session.hasExited {
            HStack {
                if let host = session.disconnectedHost {
                    Label("Disconnected from \(host)", systemImage: "bolt.horizontal.slash")
                } else if session.isEnvironmentUnavailable {
                    Label("Environment unavailable", systemImage: "exclamationmark.triangle")
                } else {
                    SessionExitLabel(code: session.exitCode)
                }
                Spacer()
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
