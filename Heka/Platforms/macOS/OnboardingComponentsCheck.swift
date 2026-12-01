import Foundation
import Observation

@MainActor @Observable final class OnboardingComponentsCheck {
    private(set) var statuses: [OnboardingComponent: InstallationStatus] = [:]
    private(set) var installations: [OnboardingComponent: OnboardingSetupCheck.Installation] = [:]
    @ObservationIgnored private var installers: [OnboardingComponent: any Installer] = [:]

    private(set) var pendingUpdates: [String] = []

    func status(of component: OnboardingComponent) -> InstallationStatus? { statuses[component] }

    func installation(of component: OnboardingComponent) -> OnboardingSetupCheck.Installation { installations[component] ?? .idle }

    func canInstall(_ component: OnboardingComponent) -> Bool {
        installers[component] != nil && statuses[component]?.canInstall == true && installation(of: component) != .running
    }

    func refresh() async {
        for component in OnboardingComponent.allCases {
            if installers[component] == nil { await load(component) }
            if let installer = installers[component] { statuses[component] = await Self.status(of: installer) }
        }
        pendingUpdates = await Self.pendingUpdates(of: Array(installers.values))
    }

    func install(_ component: OnboardingComponent) async {
        guard let installer = installers[component], canInstall(component) else { return }
        installations[component] = .running
        do {
            try await Self.install(installer)
            installations[component] = .idle
        } catch {
            installations[component] = .failed(error.localizedDescription)
        }
        statuses[component] = await Self.status(of: installer)
    }

    private func load(_ component: OnboardingComponent) async {
        do {
            installers[component] = try await component.load()
        } catch {
            installations[component] = .failed(error.localizedDescription)
        }
    }

    @concurrent private static func status(of installer: any Installer) async -> InstallationStatus {
        installer.status
    }

    @concurrent private static func pendingUpdates(of installers: [any Installer]) async -> [String] {
        installers.compactMap(\.pendingUpdate)
    }

    @concurrent private static func install(_ installer: any Installer) async throws {
        try installer.install()
    }
}
