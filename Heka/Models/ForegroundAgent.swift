import Foundation

struct ForegroundAgent: Equatable, Sendable {
    struct Probe: Equatable, Sendable {
        let agentGroup: Int32?
        let foregroundGroup: Int32
        let generatesSignals: Bool
    }

    let pid: Int32
    let group: Int32

    init?(pid: Int32, shellPID: Int32, probe: Probe) {
        guard pid > 0, let group = probe.agentGroup, group > 1, group == probe.foregroundGroup, group != shellPID else { return nil }
        self.pid = pid
        self.group = group
    }

    func isRunning(_ probe: Probe) -> Bool {
        probe.agentGroup == group
    }

    func acceptsInterrupt(_ probe: Probe) -> Bool {
        isRunning(probe) && probe.foregroundGroup == group && !probe.generatesSignals
    }
}
