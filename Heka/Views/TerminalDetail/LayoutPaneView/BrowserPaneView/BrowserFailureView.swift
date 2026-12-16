import SwiftUI

struct BrowserFailureView: View {
    let page: BrowserPage
    let failure: BrowserFailure

    private var title: LocalizedStringKey {
        switch failure {
        case .refused(let host): "Nothing is listening on \(host)"
        case .dns(let host): "Can’t find \(host)"
        case .offline: "You’re offline"
        case .timedOut(let host): "\(host) took too long to answer"
        case .tls(let host, _): "The connection to \(host) isn’t secure"
        case .crashed: "The page crashed"
        case .other: "The page couldn’t be loaded"
        }
    }

    private var detail: String {
        switch failure {
        case .refused: String(localized: "The server may not be started. Start it in a terminal, then retry.")
        case .dns: String(localized: "Check the spelling of the address and your network connection.")
        case .offline: String(localized: "Check your network connection, then retry.")
        case .timedOut: String(localized: "The server did not answer in time. Retry, or check that it is running.")
        case .tls(_, let detail): String(localized: "\(detail) Heka only skips certificate checks for addresses on this Mac, such as localhost.")
        case .crashed: String(localized: "The web content process stopped. Reload to try again.")
        case .other(let message): message
        }
    }

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: failure == .crashed ? "exclamationmark.octagon" : "network.slash")
        } description: {
            Text(detail)
            if failure.isRefused {
                Toggle(isOn: Binding(get: { page.retriesWhenAvailable }, set: { page.setRetriesWhenAvailable($0) })) {
                    Text(page.retriesWhenAvailable ? "Retrying every 5 seconds (\(page.retryAttempt)/\(BrowserPage.maximumRetries))" : "Retry when available")
                }
                .toggleStyle(.checkbox)
            }
        } actions: {
            Button(failure == .crashed ? "Reload" : "Retry") { page.reload() }
            Button("Open in Default Browser") { page.openInDefaultBrowser() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }
}
