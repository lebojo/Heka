import SwiftUI

struct EnvironmentResourceFields: View {
    @Binding var cpus: Int?
    @Binding var memory: String?
    @Binding var permissions: EnvironmentPermissionOverride

    private var cpuChoices: [Int] { Array(1...max(1, ProcessInfo.processInfo.activeProcessorCount)) }
    private var memoryChoices: [Int] { [1, 2, 4, 8, 16, 32, 64].filter { UInt64($0) << 30 <= ProcessInfo.processInfo.physicalMemory } }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Picker("CPUs", selection: $cpus) {
                Text("Automatic").tag(Int?.none)
                ForEach(cpuChoices, id: \.self) { count in
                    Text(count, format: .number).tag(Int?.some(count))
                }
            }
            .fixedSize()
            Picker("Memory", selection: $memory) {
                Text("Automatic").tag(String?.none)
                ForEach(memoryChoices, id: \.self) { gigabytes in
                    Text(Int64(gigabytes) << 30, format: .byteCount(style: .memory)).tag(String?.some("\(gigabytes)G"))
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
