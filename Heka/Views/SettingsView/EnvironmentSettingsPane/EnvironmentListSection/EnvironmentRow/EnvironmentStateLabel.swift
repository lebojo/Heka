import SwiftUI

struct EnvironmentStateLabel: View {
    let state: EnvironmentState
    var isRemote = false

    var body: some View {
        Group {
            switch state {
            case .running where isRemote:
                Label("Connected", systemImage: "bolt.horizontal.circle.fill")
                    .foregroundStyle(Color.success)
            case .stopped where isRemote:
                Label("Disconnected", systemImage: "bolt.horizontal.circle")
                    .foregroundStyle(Color.textSecondary)
            case .starting where isRemote:
                Label("Connecting…", systemImage: "arrow.up.circle")
                    .foregroundStyle(Color.textSecondary)
            case .running:
                Label("Running", systemImage: "play.circle.fill")
                    .foregroundStyle(Color.success)
            case .stopped:
                Label("Stopped", systemImage: "stop.circle")
                    .foregroundStyle(Color.textSecondary)
            case .starting:
                Label("Starting…", systemImage: "arrow.up.circle")
                    .foregroundStyle(Color.textSecondary)
            case .stopping:
                Label("Stopping…", systemImage: "arrow.down.circle")
                    .foregroundStyle(Color.textSecondary)
            case .missing:
                Label("Not Created", systemImage: "circle.dashed")
                    .foregroundStyle(Color.textSecondary)
                    .help("Its container doesn’t exist. Starting the environment creates it again and keeps its home folder.")
                    .accessibilityHint("Its container doesn’t exist. Starting the environment creates it again and keeps its home folder.")
            case .unavailable(let reason):
                Label("Unavailable", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Color.warning)
                    .help(reason)
                    .accessibilityHint(reason)
            }
        }
        .font(.callout)
        .labelStyle(.titleAndIcon)
    }
}
