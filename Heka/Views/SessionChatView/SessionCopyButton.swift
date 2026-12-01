import SwiftUI

struct SessionCopyButton: View {
    @State private var didCopy = false
    @State private var copyCount = 0

    let text: String

    private var title: LocalizedStringKey { didCopy ? "Copied" : "Copy Message" }

    var body: some View {
        Button(title, systemImage: didCopy ? "checkmark" : "doc.on.doc", action: copy)
            .contentTransition(.symbolEffect(.replace))
            .help("Copy Message")
            .task(id: copyCount) {
                guard didCopy else { return }
                try? await Task.sleep(for: Motion.copyFeedback)
                guard !Task.isCancelled else { return }
                didCopy = false
            }
    }

    private func copy() {
        PlatformClipboard.copy(text)
        didCopy = true
        copyCount += 1
    }
}
