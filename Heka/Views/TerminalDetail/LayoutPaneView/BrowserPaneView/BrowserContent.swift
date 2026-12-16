import SwiftUI

struct BrowserContent: View {
    let page: BrowserPage
    let address: String

    var body: some View {
        ZStack {
            if let webView = page.webView { BrowserWebView(webView: webView) }
            if let failure = page.failure {
                BrowserFailureView(page: page, failure: failure)
            } else if address.isEmpty, page.url == nil {
                ContentUnavailableView("Enter an Address", systemImage: "globe",
                                       description: Text("Type localhost:3000 or example.com above to open a page. It loads only while this pane is shown."))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            if let notice = page.notice { BrowserNoticeBar(text: notice) { page.notice = nil } }
        }
    }
}
