#if os(macOS)
import SwiftUI

struct SidebarRevealReader<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(WindowSelection.self) private var window

    @State private var task: Task<Void, Never>?

    let content: Content

    var body: some View {
        ScrollViewReader { proxy in
            content
                .onChange(of: window.revealRequest, initial: true) { _, request in
                    guard let request else { return }
                    task?.cancel()
                    task = Task { await reveal(request, using: proxy) }
                }
        }
    }

    private func reveal(_ request: SidebarReveal, using proxy: ScrollViewProxy) async {
        window.highlightedBlockID = nil
        try? await Task.sleep(for: .milliseconds(120))
        guard !Task.isCancelled else { return }
        proxy.scrollTo(request.blockID, anchor: .center)
        window.highlightedBlockID = request.blockID
        window.revealRequest = nil
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 1400 : 400))
        guard !Task.isCancelled else { return }
        if reduceMotion {
            window.highlightedBlockID = nil
        } else {
            withAnimation(.easeOut(duration: 1)) { window.highlightedBlockID = nil }
        }
    }
}
#endif
