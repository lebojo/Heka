import SwiftUI

struct EnvironmentTemplateSummary: View {
    let report: EnvironmentTemplateReport

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Copied \(report.copied.count) items from This Mac.")
                .font(.caption).foregroundStyle(Color.textSecondary)
                .help(report.copied.joined(separator: "\n"))
            if !report.withheld.isEmpty {
                Text("Secrets were left out: \(report.withheld.joined(separator: ", "))")
                    .font(.caption).foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !report.failed.isEmpty {
                Text("Couldn’t copy: \(report.failed.joined(separator: ", "))")
                    .font(.caption).foregroundStyle(Color.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
