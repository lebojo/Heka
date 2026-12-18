import WebKit

@MainActor final class McpAppSchemeHandler: NSObject, WKURLSchemeHandler {
    let url: URL
    private let data: Data
    private let contentSecurityPolicy: String

    init(document: McpAppDocument) {
        url = URL(string: "\(McpAppScript.scheme)://\(UUID().uuidString.lowercased())/index.html")!
        data = Data(document.html.utf8)
        contentSecurityPolicy = document.policy.contentSecurityPolicy
        super.init()
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        let requested = urlSchemeTask.request.url
        let isDocument = requested?.host() == url.host() && requested?.path() == url.path()
        let status = isDocument ? 200 : 404
        let headers = isDocument ? McpAppScript.headers(contentSecurityPolicy: contentSecurityPolicy) : ["Content-Type": "text/plain"]
        guard let address = requested, let response = HTTPURLResponse(url: address, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(isDocument ? data : Data())
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {}
}
