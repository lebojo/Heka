import SwiftUI

struct EnvironmentTemplateField: View {
    @Binding var template: EnvironmentTemplate

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Picker("Template", selection: $template) {
                ForEach(EnvironmentTemplate.allCases) { template in
                    Text(template.title).tag(template)
                }
            }
            .fixedSize()
            Text(template.detail)
                .font(.caption).foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
