#if os(macOS)
import SwiftUI

struct NewWindowButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("New Window") { openWindow(value: WindowSeed()) }
            .keyboardShortcut(.newWindow)
    }
}
#endif
