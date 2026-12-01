import SwiftUI

struct OnboardingComponentAction: View {
    let check: OnboardingComponentsCheck
    let component: OnboardingComponent

    var body: some View {
        if let status = check.status(of: component), status.canInstall {
            Button(status.actionTitle) {
                Task { await check.install(component) }
            }
            .disabled(!check.canInstall(component))
        }
    }
}
