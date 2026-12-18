import SwiftUI

struct OnboardingReplayButton: View {
    @AppStorage(OnboardingKey.replayRequested) private var isReplayRequested = false

    @Environment(\.openWindow) private var openWindow

    let store: WorkspaceStore

    var body: some View {
        Button("Show Welcome Tour") {
            if store.windows.isEmpty { openWindow(value: WindowSeed()) }
            isReplayRequested = true
        }
    }
}
