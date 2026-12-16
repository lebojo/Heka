import Foundation

extension EnvironmentState {
    var switcherTitle: String {
        switch self {
        case .running: String(localized: "Running")
        case .stopped: String(localized: "Stopped")
        case .starting: String(localized: "Starting…")
        case .stopping: String(localized: "Stopping…")
        case .missing: String(localized: "Missing")
        case .unavailable: String(localized: "Unavailable")
        }
    }
}

extension EnvironmentSummary {
    var displaySymbol: SidebarSymbol { symbol ?? (isContainer ? .cube : isSSH ? .server : isLocal ? .briefcase : .laptop) }

    var switcherTitle: String {
        var parts = [name]
        if isContainer || isSSH { parts.append(state.switcherTitle) }
        if activeAgents > 0 { parts.append(String(localized: "\(activeAgents) active")) }
        return parts.joined(separator: " · ")
    }
}
