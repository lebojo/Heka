import SwiftUI

struct EnvironmentResourceFields: View {
    @Binding var cpus: Int?
    @Binding var memory: String?
    @Binding var permissions: EnvironmentPermissionOverride

    private let choices = EnvironmentResourceChoices.current

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Picker("CPUs", selection: $cpus) {
                Text("Automatic").tag(Int?.none)
                ForEach(choices.cpuCounts, id: \.self) { count in
                    Text(count, format: .number).tag(Int?.some(count))
                }
            }
            .fixedSize()
            Picker("Memory", selection: $memory) {
                Text("Automatic").tag(String?.none)
                ForEach(choices.memorySizes) { size in
                    Text(size.bytes, format: .byteCount(style: .memory)).tag(String?.some(size.value))
                }
            }
            .fixedSize()
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Picker("Without asking for permission", selection: $permissions) {
                    ForEach(EnvironmentPermissionOverride.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                .fixedSize()
                Text("Agents started in this environment follow this choice instead of Settings › Agents.")
                    .font(.caption).foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
