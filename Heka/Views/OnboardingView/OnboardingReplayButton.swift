import SwiftUI
import AppKit

struct OnboardingReplayButton: View {
    @AppStorage(OnboardingKey.replayRequested) private var isReplayRequested = false

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Show Welcome Tour") {
            if !NSApp.windows.contains(where: { $0.identifier?.rawValue.hasPrefix("workspace") == true }) { openWindow(value: WindowSeed()) }
            isReplayRequested = true
        }
    }
}
