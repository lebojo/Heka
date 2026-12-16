import WebKit

@MainActor final class McpAppMessageProxy: NSObject, WKScriptMessageHandler {
    weak var page: McpAppPage?

    init(page: McpAppPage) {
        self.page = page
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        page?.receive(message.body, isMainFrame: message.frameInfo.isMainFrame)
    }
}
