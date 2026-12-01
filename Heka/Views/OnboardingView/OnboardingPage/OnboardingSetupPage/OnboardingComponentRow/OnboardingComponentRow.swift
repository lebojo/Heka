import SwiftUI

struct OnboardingComponentRow: View {
    let check: OnboardingComponentsCheck
    let component: OnboardingComponent

    private var installation: OnboardingSetupCheck.Installation { check.installation(of: component) }

    private var status: OnboardingCheckStatus {
        guard let status = check.status(of: component) else {
            return installation.failure == nil ? .checking : .problem("Unavailable")
        }
        if installation == .running { return status == .outdated ? .working("Updating…") : .working("Installing…") }
        if installation.failure != nil { return status == .outdated ? .problem("Update failed") : .problem("Installation failed") }
        switch status {
        case .installed: return .ready("Installed")
        case .outdated: return .problem("Update available")
        case .notInstalled: return .problem("Not installed")
        case .incomplete: return .problem("Incomplete installation")
        case .conflict: return .problem("Another file has this name")
        }
    }

    var body: some View {
        OnboardingCheckRow(title: component.title, status: status,
                           accessory: OnboardingComponentAction(check: check, component: component))
        if let failure = installation.failure {
            Text(failure)
                .font(.caption)
                .foregroundStyle(Color.danger)
                .lineLimit(4)
                .textSelection(.enabled)
        }
    }
}
