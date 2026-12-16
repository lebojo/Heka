import PDFKit
import SwiftUI

struct RichPDFPreview: View {
    @State private var navigator = RichPDFNavigator()

    let url: URL
    let revision: Int

    var body: some View {
        VStack(spacing: 0) {
            switch navigator.status {
            case .loading:
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            case .locked:
                ContentUnavailableView("Password-Protected PDF", systemImage: "lock.doc",
                                       description: Text("Open this file in its default app to enter the password."))
            case .failed:
                ContentUnavailableView("Can’t Show This PDF", systemImage: "doc.badge.ellipsis",
                                       description: Text("This file is damaged or in a format the system can’t decode."))
            case .ready:
                RichPDFView(navigator: navigator)
                Divider()
                HStack(spacing: Spacing.l) {
                    Button("Previous Page", systemImage: "chevron.up", action: navigator.previous).disabled(!navigator.canGoBack)
                    Text("Page \(navigator.page) of \(navigator.count)").monospacedDigit()
                    Button("Next Page", systemImage: "chevron.down", action: navigator.next).disabled(!navigator.canGoForward)
                }
                .labelStyle(.iconOnly)
                .padding(Spacing.m)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: revision) { await navigator.load(url) }
        .onReceive(NotificationCenter.default.publisher(for: .PDFViewPageChanged, object: navigator.view)) { _ in navigator.updatePage() }
        .onDisappear { navigator.release() }
    }
}
