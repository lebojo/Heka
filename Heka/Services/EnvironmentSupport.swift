import Foundation
import Darwin

struct SystemFacts: Equatable, Sendable {
    var isAppleSilicon: Bool
    var osMajorVersion: Int
    var containerExecutable: URL?

    static func current() -> SystemFacts {
        SystemFacts(isAppleSilicon: hasArm64(), osMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
                    containerExecutable: ContainerCLIEngine.locate())
    }

    private static func hasArm64() -> Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
    }
}

enum EnvironmentAvailability: Equatable, Sendable {
    case unsupportedHardware
    case unsupportedOS
    case cliMissing
    case cliTooOld(found: String, minimum: String)
    case serviceStopped
    case failed(String)
    case ready

    var isFeatureVisible: Bool {
        switch self {
        case .unsupportedHardware, .unsupportedOS: false
        case .cliMissing, .cliTooOld, .serviceStopped, .failed, .ready: true
        }
    }

    var isReady: Bool { self == .ready }

    var message: String {
        switch self {
        case .unsupportedHardware:
            String(localized: "Environments need a Mac with Apple silicon.")
        case .unsupportedOS:
            String(localized: "Environments need macOS 26 or later.")
        case .cliMissing:
            String(localized: "Environments use Apple’s container tool. Install version \(EnvironmentSupport.minimumVersion.description) or later from its releases page, then check again.")
        case .cliTooOld(let found, let minimum):
            String(localized: "Environments need container \(minimum) or later, but this Mac has version \(found). Install the latest release, then check again.")
        case .serviceStopped:
            String(localized: "The container service isn’t running. Start it to use environments.")
        case .failed(let detail):
            String(localized: "Couldn’t check the container tool: \(detail)")
        case .ready:
            String(localized: "Environments are ready.")
        }
    }
}

enum EnvironmentSupport {
    static let minimumVersion = ContainerVersion(major: 1, minor: 7)
    static let minimumOSMajor = 26
    static let releasesAddress = "https://github.com/apple/container/releases"

    static func availability(facts: SystemFacts = .current(),
                             engine: (URL) -> any ContainerEngine = { ContainerCLIEngine(executable: $0) }) async -> EnvironmentAvailability {
        guard facts.isAppleSilicon else { return .unsupportedHardware }
        guard facts.osMajorVersion >= minimumOSMajor else { return .unsupportedOS }
        guard let executable = facts.containerExecutable else { return .cliMissing }
        let engine = engine(executable)
        do {
            let version = try await engine.version()
            guard version >= minimumVersion else { return .cliTooOld(found: version.description, minimum: minimumVersion.description) }
            return try await engine.serviceStatus() == .running ? .ready : .serviceStopped
        } catch is CancellationError {
            return .failed(String(localized: "The check was cancelled."))
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
