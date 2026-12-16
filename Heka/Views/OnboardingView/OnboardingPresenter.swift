import SwiftUI

struct OnboardingPresenter: ViewModifier {
    @AppStorage(OnboardingKey.completed) private var isCompleted = false
    @AppStorage(OnboardingKey.completedRelease) private var completedRelease = ""
    @AppStorage(OnboardingKey.replayRequested) private var isReplayRequested = false
    @AppStorage(OnboardingKey.acknowledgedUpdates) private var acknowledgedUpdates = ""

    @Environment(WorkspaceStore.self) private var store

    @State private var presentedStep: OnboardingStep?
    @State private var pendingUpdates = ""
    @State private var wasDismissed = false

    let window: WindowState

    private var isEnabled: Bool { window.isLeader }

    func body(content: Content) -> some View {
        content
            .sheet(item: $presentedStep, onDismiss: dismissed) { step in
                OnboardingView(step: step)
            }
            .onChange(of: isEnabled, initial: true) {
                presentReplay()
                presentOnLaunch()
            }
            .task(id: isEnabled) { await presentUpdates() }
            .onChange(of: isReplayRequested, initial: true) { presentReplay() }
    }

    private func presentOnLaunch() {
        guard isEnabled, presentedStep == nil else { return }
        let launch = OnboardingLaunch(isCompleted: isCompleted, completedRelease: completedRelease,
                                      currentRelease: OnboardingLaunch.currentRelease,
                                      isWorkspaceEmpty: store.projects.isEmpty && store.folders.isEmpty)
        switch launch {
        case .none: break
        case .complete: markCompleted()
        case .present(let step): presentedStep = step
        }
    }

    private func presentUpdates() async {
        guard isEnabled else { return }
        let components = OnboardingComponentsCheck()
        await components.refresh()
        guard let reminder = OnboardingLaunch.updateReminder(pending: components.pendingUpdates, acknowledged: acknowledgedUpdates) else { return }
        guard OnboardingLaunch.remindsUpdates(isCompleted: isCompleted, presented: presentedStep, wasDismissed: wasDismissed) else { return }
        pendingUpdates = reminder
        if presentedStep == nil { presentedStep = .setup }
    }

    private func presentReplay() {
        guard isEnabled, isReplayRequested else { return }
        isReplayRequested = false
        presentedStep = .welcome
        window.focusWindow?()
    }

    private func dismissed() {
        wasDismissed = true
        markCompleted()
    }

    private func markCompleted() {
        isCompleted = true
        completedRelease = OnboardingLaunch.currentRelease
        if !pendingUpdates.isEmpty { acknowledgedUpdates = pendingUpdates }
    }
}
