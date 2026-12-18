import AppKit
import WebKit

extension BrowserPage: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url, let scheme = url.scheme?.lowercased() else { return .cancel }
        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        if scheme == "blob", navigationAction.shouldPerformDownload { return .download }
        switch scheme {
        case "http", "https": return navigationAction.shouldPerformDownload ? .download : .allow
        case "file":
            notice = String(localized: "The browser pane doesn’t open local files.")
            return .cancel
        default:
            if ["about", "blob", "data"].contains(scheme), !isMainFrame || url.absoluteString == "about:blank" { return .allow }
            notice = String(localized: "Blocked a link to “\(scheme):”. The browser pane opens http and https addresses only.")
            return .cancel
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if navigationResponse.isForMainFrame, let status = (navigationResponse.response as? HTTPURLResponse)?.statusCode {
            noteHTTPStatus(status >= 400 ? status : nil)
        }
        return navigationResponse.canShowMIMEType ? .allow : .download
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        clearFailure()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finishNavigation()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        fail(error, url: webView.url)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        fail(error, url: nil)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        crash()
    }

    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        if [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodNTLM].contains(space.authenticationMethod) {
            guard let credential = await askCredentials(for: space, previousFailures: challenge.previousFailureCount) else { return (.cancelAuthenticationChallenge, nil) }
            return (.useCredential, credential)
        }
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust, let trust = space.serverTrust,
              WebAddress.isLoopback(space.host), !SecTrustEvaluateWithError(trust, nil) else { return (.performDefaultHandling, nil) }
        let host = space.host
        let resolved = host.lowercased().hasSuffix(".localhost") ? await Task.detached { Self.addresses(of: host) }.value : []
        guard WebAddress.isTrustedLoopback(host, resolved: resolved) else { return (.performDefaultHandling, nil) }
        notice = String(localized: "The certificate of \(space.host) isn’t trusted. Heka accepts it because the address is on this Mac (loopback only).")
        return (.useCredential, URLCredential(trust: trust))
    }

    nonisolated private static func addresses(of host: String) -> [String] {
        var hints = addrinfo(ai_flags: 0, ai_family: AF_UNSPEC, ai_socktype: SOCK_STREAM, ai_protocol: 0, ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &list) == 0, let first = list else { return [] }
        defer { freeaddrinfo(list) }
        var result: [String] = []
        for entry in sequence(first: first, next: { $0.pointee.ai_next }) {
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(entry.pointee.ai_addr, entry.pointee.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            result.append(String(cString: buffer))
        }
        return result
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }
}

extension BrowserPage: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url, ["http", "https"].contains(url.scheme?.lowercased()) { load(url) }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        _ = await present(message: message, frame: frame, buttons: [String(localized: "OK")], input: nil)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        await present(message: message, frame: frame, buttons: [String(localized: "OK"), String(localized: "Cancel")], input: nil) == .alertFirstButtonReturn
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? {
        let field = NSTextField(string: defaultText ?? "")
        field.frame.size.width = 260
        let button = await present(message: prompt, frame: frame, buttons: [String(localized: "OK"), String(localized: "Cancel")], input: field)
        return button == .alertFirstButtonReturn ? field.stringValue : nil
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        guard let window = webView.window else { return nil }
        return await withCheckedContinuation { continuation in
            panel.beginSheetModal(for: window) { response in continuation.resume(returning: response == .OK ? panel.urls : nil) }
        }
    }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
        notice = String(localized: "\(origin.host) asked to use the camera or microphone. Heka’s browser pane always denies it.")
        decisionHandler(.deny)
    }

    func webView(_ webView: WKWebView, requestDeviceOrientationAndMotionPermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo) async -> WKPermissionDecision {
        .deny
    }

    private func askCredentials(for space: URLProtectionSpace, previousFailures: Int) async -> URLCredential? {
        guard let window = webView?.window else { return nil }
        let user = NSTextField(frame: NSRect(x: 0, y: 28, width: 260, height: 22))
        user.placeholderString = String(localized: "Username")
        let password = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 22))
        password.placeholderString = String(localized: "Password")
        let fields = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 50))
        fields.addSubview(user)
        fields.addSubview(password)
        let alert = NSAlert()
        alert.messageText = String(localized: "\(space.host) asks for a username and password")
        alert.informativeText = previousFailures > 0
            ? String(localized: "The username or password was refused. Try again.")
            : String(localized: "Sign in to \(space.realm ?? space.host). Heka keeps these only until you quit.")
        alert.addButton(withTitle: String(localized: "Sign In"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.accessoryView = fields
        alert.window.initialFirstResponder = user
        let response = await withCheckedContinuation { continuation in
            alert.beginSheetModal(for: window) { continuation.resume(returning: $0) }
        }
        guard response == .alertFirstButtonReturn else { return nil }
        return URLCredential(user: user.stringValue, password: password.stringValue, persistence: .forSession)
    }

    private func present(message: String, frame: WKFrameInfo, buttons: [String], input: NSView?) async -> NSApplication.ModalResponse {
        guard let window = webView?.window else { return .abort }
        let alert = NSAlert()
        alert.messageText = String(localized: "The page at \(frame.request.url?.host(percentEncoded: false) ?? "") says:")
        alert.informativeText = String(message.prefix(2000))
        buttons.forEach { alert.addButton(withTitle: $0) }
        alert.accessoryView = input
        return await withCheckedContinuation { continuation in
            alert.beginSheetModal(for: window) { continuation.resume(returning: $0) }
        }
    }
}

extension BrowserPage: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        guard let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else {
            notice = String(localized: "The Downloads folder couldn’t be found, so the download was cancelled.")
            return nil
        }
        let name = (suggestedFilename as NSString).lastPathComponent.trimmingCharacters(in: CharacterSet(charactersIn: "./ "))
        let destination = Self.uniqueDestination(named: name.isEmpty ? "download" : name, in: folder)
        recordDownload(download, destination: destination)
        notice = String(localized: "Downloading “\(destination.lastPathComponent)” to your Downloads folder…")
        return destination
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let destination = finishedDownload(download) else { return }
        notice = String(localized: "Downloaded “\(destination.lastPathComponent)” to your Downloads folder.")
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        guard !wasCancelled(download) else { return }
        let name = finishedDownload(download)?.lastPathComponent ?? ""
        notice = String(localized: "The download of “\(name)” failed: \(error.localizedDescription)")
    }

    private static func uniqueDestination(named name: String, in folder: URL) -> URL {
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)")
            index += 1
        }
        return candidate
    }
}
