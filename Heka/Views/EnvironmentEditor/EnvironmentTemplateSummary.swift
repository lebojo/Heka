import SwiftUI

struct EnvironmentTemplateSummary: View {
    let report: EnvironmentTemplateReport

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Copied \(report.copied.count) items from This Mac.")
                .font(.caption).foregroundStyle(Color.textSecondary)
                .help(report.copied.joined(separator: "\n"))
            if !report.failed.isEmpty {
                Text("Couldn’t copy: \(report.failed.joined(separator: ", "))")
                    .font(.caption).foregroundStyle(Color.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
