import SwiftUI

struct McpAppLiveView: View {
    let page: McpAppPage

    private var isAskingForLink: Binding<Bool> {
        Binding { page.link != nil } set: { isPresented in
            if !isPresented { page.declineLink() }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            switch page.phase {
            case .loading:
                ProgressView("Loading the view…").controlSize(.small)
            case .ready:
                if let webView = page.webView {
                    McpAppWebView(webView: webView)
                        .frame(height: page.height)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.m))
                        .overlay { RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Color.fill, lineWidth: Stroke.hairline) }
                }
            case .failed(let message):
                Label { Text(verbatim: message).textSelection(.enabled) } icon: { Image(systemName: "exclamationmark.triangle") }
                    .font(Font.caption).foregroundStyle(Color.danger)
                Button("Try Again") { page.reload() }
            case .crashed:
                Label("The view stopped unexpectedly.", systemImage: "exclamationmark.octagon").font(Font.caption).foregroundStyle(Color.danger)
                Button("Reload View") { page.reload() }
            }
            ForEach(page.notices, id: \.self) { notice in
                HStack(spacing: Spacing.m) {
                    Text(verbatim: notice).font(Font.caption).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    Button("Dismiss", systemImage: "xmark") { page.dismissNotice(notice) }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
            }
        }
        .confirmationDialog("Open this link in your browser?", isPresented: isAskingForLink, presenting: page.link) { _ in
            Button("Open Link") { page.confirmLink() }
            Button("Cancel", role: .cancel) { page.declineLink() }
        } message: { request in
            Text(verbatim: request.url.absoluteString)
        }
    }
}
