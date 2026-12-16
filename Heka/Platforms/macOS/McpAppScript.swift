import WebKit

@MainActor enum McpAppScript {
    static let scheme = "heka-app"
    static let handlerName = "hekaApp"
    static let world = WKContentWorld.world(name: "HekaMcpApp")
    static let deliver = "window.hekaDeliver(text);"

    static let source = """
    (function () {
      const handler = window.webkit.messageHandlers.hekaApp;
      window.addEventListener('message', function (event) {
        if (!event.isTrusted || event.source !== window || !event.data || event.data.jsonrpc !== '2.0') { return; }
        event.stopImmediatePropagation();
        let text;
        try { text = JSON.stringify(event.data); } catch (error) { return; }
        if (typeof text === 'string') { handler.postMessage(text); }
      }, true);
      window.hekaDeliver = function (text) {
        window.dispatchEvent(new MessageEvent('message', { data: JSON.parse(text), source: window, origin: window.location.origin }));
      };
    })();
    """

    static func headers(contentSecurityPolicy: String) -> [String: String] {
        ["Content-Type": "text/html; charset=utf-8",
         "Content-Security-Policy": contentSecurityPolicy,
         "Permissions-Policy": "accelerometer=(), camera=(), geolocation=(), gyroscope=(), microphone=(), payment=(), usb=()",
         "Referrer-Policy": "no-referrer",
         "X-Content-Type-Options": "nosniff",
         "Cache-Control": "no-store"]
    }
}
