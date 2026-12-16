#if os(macOS)
import SwiftUI

struct OpenInNewWindowButton: View {
    @Environment(\.openWindow) private var openWindow

    let title: LocalizedStringKey
    let terminalID: UUID?

    var body: some View {
        Button(title, systemImage: "macwindow.badge.plus") {
            openWindow(value: WindowSeed(terminalID: terminalID, takesOver: true))
        }
        .disabled(terminalID == nil)
        .help(terminalID == nil ? Text("Open a terminal first: a window shows a terminal.") : Text("Show it in its own window"))
    }
}
#endif
