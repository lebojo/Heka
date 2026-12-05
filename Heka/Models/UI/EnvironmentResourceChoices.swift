import Foundation

struct EnvironmentResourceChoices: Sendable {
    struct MemorySize: Hashable, Identifiable, Sendable {
        let gigabytes: Int

        var id: Int { gigabytes }
        var bytes: Int64 { Int64(gigabytes) << 30 }
        var value: String { "\(gigabytes)G" }
    }

    static let memoryGigabytes = [1, 2, 4, 8, 16, 32, 64]

    static var current: EnvironmentResourceChoices {
        EnvironmentResourceChoices(processorCount: ProcessInfo.processInfo.activeProcessorCount,
                                   physicalMemory: ProcessInfo.processInfo.physicalMemory)
    }

    let cpuCounts: [Int]
    let memorySizes: [MemorySize]

    init(processorCount: Int, physicalMemory: UInt64) {
        cpuCounts = Array(1...max(1, processorCount))
        memorySizes = Self.memoryGigabytes.filter { UInt64($0) << 30 <= physicalMemory }.map(MemorySize.init)
    }
}
