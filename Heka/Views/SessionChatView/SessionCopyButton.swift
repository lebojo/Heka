import SwiftUI

struct SessionCopyButton: View {
    @State private var didCopy = false

    let text: String

    private var title: LocalizedStringKey { didCopy ? "Copied" : "Copy Message" }

    var body: some View {
        Button(title, systemImage: didCopy ? "checkmark" : "doc.on.doc", action: copy)
            .contentTransition(.symbolEffect(.replace))
            .help("Copy Message")
            .task(id: didCopy) {
                guard didCopy else { return }
                try? await Task.sleep(for: Motion.copyFeedback)
                didCopy = false
            }
    }

    private func copy() {
        PlatformClipboard.copy(text)
        didCopy = true
    }
}
