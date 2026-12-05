import SwiftUI

struct EnvironmentDeletionSummary: View {
    let report: EnvironmentDeletionReport?
    let openTerminals: Int
    let projects: Int
    let home: URL

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text("What stops").font(Font.label)
            LabeledContent("Open terminals") { Text(openTerminals, format: .number) }
            LabeledContent("Projects in the sidebar") { Text(projects, format: .number) }
            Text("What’s in its home folder").font(Font.label).padding(.top, Spacing.s)
            if let report {
                LabeledContent("Size") { Text(report.homeSize, format: .byteCount(style: .file)) }
                LabeledContent("Projects") { Text(report.projectList) }
                LabeledContent("Conversations") { Text(report.conversationSummary) }
                LabeledContent("Sign-ins") { Text(report.signInList) }
                LabeledContent("Installed tools") { Text(report.toolList) }
                Text("What stays").font(Font.label).padding(.top, Spacing.s)
                LabeledContent("Shared volumes") { Text(report.sharedVolumeList) }
            } else {
                HStack(spacing: Spacing.s) {
                    ProgressView().controlSize(.small)
                    Text("Measuring the home folder…").foregroundStyle(Color.textSecondary)
                }
            }
            Text("Delete Container Only keeps the home folder at \(home.path.abbreviatingHome).")
                .font(.caption).foregroundStyle(Color.textSecondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Spacing.s)
        }
        .font(Font.callout)
    }
}
