import AppKit
import Observation
import WebKit

@MainActor @Observable final class McpAppPage: NSObject {
    enum Phase: Equatable {
        case loading
        case ready
        case failed(String)
        case crashed
    }

    struct LinkRequest: Equatable {
        let requestID: RuntimeJSON?
        let url: URL
    }

    static let startTimeout: Duration = .seconds(10)

    let reference: McpAppReference
    private(set) var phase = Phase.loading
    private(set) var height = McpAppBridge.defaultHeight
    private(set) var webView: WKWebView?
    private(set) var isCalling = false
    private(set) var notices: [String] = []
    var link: LinkRequest?

    @ObservationIgnored private let runtime: @MainActor () -> (any McpAppRuntime)?
    @ObservationIgnored private var document: McpAppDocument?
    @ObservationIgnored private var schemeHandler: McpAppSchemeHandler?
    @ObservationIgnored private var proxy: McpAppMessageProxy?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var starting: Task<Void, Never>?
    @ObservationIgnored private var calling: Task<Void, Never>?
    @ObservationIgnored private var isInitialized = false
    @ObservationIgnored private var isDark = false

    init(reference: McpAppReference, runtime: @escaping @MainActor () -> (any McpAppRuntime)?) {
        self.reference = reference
        self.runtime = runtime
    }

    func open(isDark: Bool) {
        self.isDark = isDark
        phase = .loading
        loading?.cancel()
        loading = Task { [weak self] in
            await self?.load()
        }
    }

    func reload() {
        release()
        notices = []
        open(isDark: isDark)
    }

    func close() {
        release()
        phase = .loading
    }

    func setDark(_ dark: Bool) {
        guard dark != isDark else { return }
        isDark = dark
        guard isInitialized else { return }
        send(McpAppBridge.notification("ui/notifications/host-context-changed", ["theme": dark ? "dark" : "light"]))
    }

    func dismissNotice(_ notice: String) {
        notices.removeAll { $0 == notice }
    }

    func note(_ notice: String) {
        guard !notices.contains(notice) else { return }
        notices.append(notice)
        if notices.count > 5 { notices.removeFirst() }
    }

    func confirmLink() {
        guard let request = link else { return }
        link = nil
        NSWorkspace.shared.open(request.url)
        if let id = request.requestID { send(McpAppBridge.response(id: id, result: .object([:]))) }
    }

    func declineLink() {
        guard let request = link else { return }
        link = nil
        if let id = request.requestID {
            send(McpAppBridge.error(id: id, code: -32000, message: String(localized: "The user declined to open the link.")))
        }
    }

    func isDocument(_ url: URL) -> Bool {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.fragment = nil
        return parts?.url == schemeHandler?.url
    }

    func receive(_ body: Any, isMainFrame: Bool) {
        guard isMainFrame, let text = body as? String else { return }
        switch McpAppBridge.decode(text) {
        case .initialize(let id):
            send(McpAppBridge.response(id: id, result: McpAppBridge.initializeResult(for: context)))
        case .initialized:
            deliverToolData()
        case .sizeChanged(let newHeight):
            if abs(newHeight - height) >= 1 { height = newHeight }
        case .openLink(let id, let url):
            requestLink(url, requestID: id)
        case .callTool(let id, let name, let arguments):
            callTool(id: id, name: name, arguments: arguments)
        case .ping(let id):
            send(McpAppBridge.response(id: id, result: .object([:])))
        case .refuse(let id, let code, let message):
            send(McpAppBridge.error(id: id, code: code, message: message))
        case .rejected(let message):
            note(message)
        case .ignored:
            break
        }
    }

    func requestLink(_ url: URL, requestID: RuntimeJSON?) {
        guard link == nil else {
            let busy = String(localized: "Another link is waiting for the user’s answer.")
            if let id = requestID { send(McpAppBridge.error(id: id, code: -32000, message: busy)) } else { note(busy) }
            return
        }
        link = LinkRequest(requestID: requestID, url: url)
    }

    func navigationFinished() {
        starting?.cancel()
        starting = Task { [weak self] in
            try? await Task.sleep(for: Self.startTimeout)
            guard !Task.isCancelled, let self, !isInitialized else { return }
            note(String(localized: "The view has not started: it did not send its initialization message. It may not follow the MCP Apps protocol."))
        }
    }

    func fail(_ message: String) {
        release()
        phase = .failed(message)
    }

    func crash() {
        release()
        phase = .crashed
    }

    private var context: McpAppBridge.Context {
        McpAppBridge.Context(tool: reference.tool, callID: reference.callID, isDark: isDark,
                             version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0")
    }

    private func load() async {
        guard let runtime = runtime() else {
            phase = .failed(String(localized: "Interactive views open only in native sessions on This Mac."))
            return
        }
        do {
            let loaded = try await runtime.loadApp(reference)
            guard !Task.isCancelled else { return }
            present(loaded)
        } catch {
            guard !Task.isCancelled else { return }
            phase = .failed(error.localizedDescription)
        }
    }

    private func present(_ loaded: McpAppDocument) {
        document = loaded
        loaded.notices.forEach(note)
        let handler = McpAppSchemeHandler(document: loaded)
        let proxy = McpAppMessageProxy(page: self)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.preferences.isElementFullscreenEnabled = false
        configuration.setURLSchemeHandler(handler, forURLScheme: McpAppScript.scheme)
        configuration.userContentController.add(proxy, contentWorld: McpAppScript.world, name: McpAppScript.handlerName)
        configuration.userContentController.addUserScript(WKUserScript(source: McpAppScript.source, injectionTime: .atDocumentStart,
                                                                      forMainFrameOnly: true, in: McpAppScript.world))
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = false
        view.allowsMagnification = false
        schemeHandler = handler
        self.proxy = proxy
        webView = view
        height = McpAppBridge.defaultHeight
        isInitialized = false
        phase = .ready
        view.load(URLRequest(url: handler.url))
    }

    private func deliverToolData() {
        guard !isInitialized, let document else { return }
        isInitialized = true
        starting?.cancel()
        send(McpAppBridge.notification("ui/notifications/tool-input", ["arguments": document.input]))
        if let result = document.result {
            send(McpAppBridge.notification("ui/notifications/tool-result", result))
        }
    }

    private func callTool(id: RuntimeJSON, name: String, arguments: RuntimeJSON) {
        guard calling == nil else {
            send(McpAppBridge.error(id: id, code: -32000, message: String(localized: "Another tool call from this view is still running.")))
            return
        }
        guard let runtime = runtime() else {
            send(McpAppBridge.error(id: id, code: -32000, message: McpAppError.unsupported(String(localized: "This agent")).localizedDescription))
            return
        }
        isCalling = true
        let app = reference
        calling = Task { [weak self] in
            let reply: String
            do {
                reply = McpAppBridge.response(id: id, result: try await runtime.callAppTool(app, tool: name, arguments: arguments))
            } catch {
                guard !Task.isCancelled else { return }
                self?.note(error.localizedDescription)
                reply = McpAppBridge.error(id: id, code: -32000, message: error.localizedDescription)
            }
            guard !Task.isCancelled, let self else { return }
            isCalling = false
            calling = nil
            send(reply)
        }
    }

    private func send(_ message: String) {
        guard let webView else { return }
        Task { [weak self] in
            do {
                _ = try await webView.callAsyncJavaScript(McpAppScript.deliver, arguments: ["text": message], in: nil, contentWorld: McpAppScript.world)
            } catch {
                self?.note(String(localized: "Heka could not send a message to the view: \(error.localizedDescription)"))
            }
        }
    }

    private func release() {
        loading?.cancel()
        starting?.cancel()
        calling?.cancel()
        loading = nil
        starting = nil
        calling = nil
        isCalling = false
        link = nil
        if let webView {
            webView.stopLoading()
            webView.navigationDelegate = nil
            webView.uiDelegate = nil
            webView.configuration.userContentController.removeAllUserScripts()
            webView.configuration.userContentController.removeScriptMessageHandler(forName: McpAppScript.handlerName, contentWorld: McpAppScript.world)
        }
        webView = nil
        schemeHandler = nil
        proxy = nil
        document = nil
        isInitialized = false
    }
}
