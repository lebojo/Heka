import SwiftUI

struct SSHDeletionSummary: View {
    let report: EnvironmentDeletionReport?
    let openTerminals: Int
    let host: String

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text("What stops").font(Font.label)
            LabeledContent("Open terminals") { Text(openTerminals, format: .number) }
            Text("What stays on \(host)").font(Font.label).padding(.top, Spacing.s)
            if let report {
                if let error = report.remoteSessionsError {
                    ErrorMessage(text: error)
                } else if report.remoteSessions.isEmpty {
                    Text("Nothing of Heka’s is left running there.").foregroundStyle(Color.textSecondary)
                } else {
                    Text("These tmux sessions keep running until you end them there (tmux -L heka kill-server ends all of them):")
                        .foregroundStyle(Color.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(report.remoteSessions, id: \.self) { session in
                        Text(session).font(Font.captionMono).textSelection(.enabled)
                    }
                }
            } else {
                HStack(spacing: Spacing.s) {
                    ProgressView().controlSize(.small)
                    Text("Looking for tmux sessions on the host…").foregroundStyle(Color.textSecondary)
                }
            }
        }
        .font(Font.callout)
    }
}
