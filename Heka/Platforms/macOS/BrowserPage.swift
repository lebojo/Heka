import AppKit
import Observation
import WebKit

@MainActor @Observable final class BrowserPage: NSObject {
    static let maximumRetries = 12
    static let retryInterval: Duration = .seconds(5)
    static let maximumTextCharacters = 20_000
    static let maximumResultCharacters = 100_000
    static let designWorld = WKContentWorld.world(name: "HekaDesignMode")

    let paneID: UUID
    private(set) var webView: WKWebView?
    private(set) var url: URL?
    private(set) var title = ""
    private(set) var isLoading = false
    private(set) var progress = 0.0
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var httpStatus: Int?
    private(set) var failure: BrowserFailure?
    private(set) var retryAttempt = 0
    private(set) var isDesignMode = false
    var selection: DesignSelection?
    var notice: String?
    private(set) var retriesWhenAvailable = false

    @ObservationIgnored var persist: (URL) -> Void = { _ in }
    @ObservationIgnored var paneExists: () -> Bool = { true }
    @ObservationIgnored private var requested: URL?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var releaseTask: Task<Void, Never>?
    @ObservationIgnored private var showing = 0
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var downloads: [ObjectIdentifier: (download: WKDownload, destination: URL)] = [:]
    @ObservationIgnored private var cancelledDownloads: Set<ObjectIdentifier> = []
    private(set) var activeDownloads = 0

    var isLive: Bool { webView != nil }

    var isShown: Bool { webView != nil && showing > 0 }

    init(paneID: UUID) {
        self.paneID = paneID
    }

    func show(address: String) {
        showing += 1
        releaseTask?.cancel()
        releaseTask = nil
        guard webView == nil else { return }
        makeWebView()
        guard !address.isEmpty else { return }
        do { load(try WebAddress.normalize(address)) }
        catch { notice = error.localizedDescription }
    }

    func hide() {
        showing = max(0, showing - 1)
        guard showing == 0 else { return }
        releaseTask?.cancel()
        releaseTask = Task { [weak self] in
            try? await Task.sleep(for: BrowserPages.hiddenLifetime)
            guard !Task.isCancelled, let self else { return }
            release()
            if !paneExists() { BrowserPages.shared.remove(paneID) }
        }
    }

    func release() {
        showing = 0
        releaseTask?.cancel()
        releaseTask = nil
        cancelRetry()
        guard let webView else { return }
        setDesignMode(false)
        observations.removeAll()
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        self.webView = nil
        url = nil
        title = ""
        isLoading = false
        progress = 0
        canGoBack = false
        canGoForward = false
        httpStatus = nil
        failure = nil
        BrowserPages.shared.trimIfIdle()
    }

    func open(_ input: String) {
        do {
            let target = try WebAddress.normalize(input)
            notice = nil
            persist(target)
            load(target)
        } catch { notice = error.localizedDescription }
    }

    func reload() {
        guard let webView else { return }
        cancelRetry()
        if failure != nil || webView.url == nil, let requested { load(requested) } else { failure = nil; webView.reload() }
    }

    func stop() {
        cancelRetry()
        webView?.stopLoading()
    }

    func setRetriesWhenAvailable(_ enabled: Bool) {
        retriesWhenAvailable = enabled
        retryAttempt = 0
        if enabled { scheduleRetry() } else { cancelRetry() }
    }

    func goBack() { webView?.goBack() }

    func goForward() { webView?.goForward() }

    func copyURL() {
        guard let address = (failure == nil ? url : nil) ?? requested ?? url else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(address.absoluteString, forType: .string)
    }

    func openInDefaultBrowser() {
        guard let address = (failure == nil ? url : nil) ?? requested ?? url else { return }
        NSWorkspace.shared.open(address)
    }

    func setDesignMode(_ enabled: Bool) {
        guard let controller = webView?.configuration.userContentController, enabled != isDesignMode else { return }
        isDesignMode = enabled
        controller.removeScriptMessageHandler(forName: BrowserDesignScript.handlerName, contentWorld: Self.designWorld)
        controller.removeAllUserScripts()
        if enabled {
            controller.add(DesignHandler(page: self), contentWorld: Self.designWorld, name: BrowserDesignScript.handlerName)
            controller.addUserScript(WKUserScript(source: BrowserDesignScript.start, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Self.designWorld))
        } else {
            selection = nil
        }
        run(enabled ? BrowserDesignScript.start : BrowserDesignScript.stop, in: Self.designWorld)
    }

    func receiveDesignMessage(_ body: Any, isMainFrame: Bool) {
        guard isDesignMode, isMainFrame else { return }
        do {
            switch try DesignSelection.decode(body, pageURL: webView?.url) {
            case .select(let chosen): selection = chosen
            case .exit: setDesignMode(false)
            }
        } catch { notice = error.localizedDescription }
    }

    func visibleText() async throws -> String {
        try await scriptText("return document.body ? document.body.innerText.slice(0, \(Self.maximumTextCharacters)) : '';", world: .defaultClient, timeout: .seconds(15))
    }

    func evaluate(_ source: String) async throws -> String {
        try await scriptText(source, world: .page, timeout: .seconds(30))
    }

    func screenshot() async throws -> Data {
        guard let webView else { throw BrowserError.notShown }
        let once = OneShot()
        return try await withCheckedThrowingContinuation { continuation in
            Task {
                do {
                    let image = try await webView.takeSnapshot(configuration: WKSnapshotConfiguration())
                    guard let tiff = image.tiffRepresentation, let data = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
                        throw BrowserError.screenshotFailed
                    }
                    once.finish { continuation.resume(returning: data) }
                } catch {
                    once.finish { continuation.resume(throwing: error) }
                }
            }
            Task {
                try? await Task.sleep(for: .seconds(15))
                once.finish { continuation.resume(throwing: BrowserError.timedOut(15)) }
            }
        }
    }

    func load(_ target: URL) {
        cancelRetry()
        failure = nil
        httpStatus = nil
        requested = target
        webView?.load(URLRequest(url: target))
    }

    func fail(_ error: any Error, url failedURL: URL?) {
        let failing = (error as NSError).userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? failedURL ?? requested
        guard let reason = BrowserFailure(error, url: failing) else { return }
        if let failing { requested = failing }
        failure = reason
        isLoading = false
        scheduleRetry()
    }

    func noteHTTPStatus(_ status: Int?) {
        httpStatus = status
    }

    func clearFailure() {
        failure = nil
    }

    func crash() {
        if let address = webView?.url { requested = address }
        failure = .crashed
        isLoading = false
    }

    func finishNavigation() {
        retryAttempt = 0
        cancelRetry()
        retriesWhenAvailable = false
        if let address = webView?.url, ["http", "https"].contains(address.scheme?.lowercased()) { persist(address) }
    }

    private func scriptText(_ source: String, world: WKContentWorld, timeout: Duration) async throws -> String {
        guard let webView else { throw BrowserError.notShown }
        let once = OneShot()
        return try await withCheckedThrowingContinuation { continuation in
            Task {
                do {
                    let value = try await webView.callAsyncJavaScript(source, arguments: [:], in: nil, contentWorld: world)
                    let text = Self.text(of: value)
                    once.finish { continuation.resume(returning: text) }
                } catch {
                    let failure = Self.scriptFailure(error)
                    once.finish { continuation.resume(throwing: failure) }
                }
            }
            Task {
                try? await Task.sleep(for: timeout)
                once.finish { continuation.resume(throwing: BrowserError.timedOut(Int(timeout.components.seconds))) }
            }
        }
    }

    private static func text(of value: Any?) -> String {
        guard let value, !(value is NSNull) else { return "" }
        let text: String
        if let string = value as? String { text = string }
        else if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() { text = number.boolValue ? "true" : "false" }
        else if JSONSerialization.isValidJSONObject(value), let data = try? JSONSerialization.data(withJSONObject: value) { text = String(decoding: data, as: UTF8.self) }
        else { text = String(describing: value) }
        return String(text.prefix(maximumResultCharacters))
    }

    private static func scriptFailure(_ error: any Error) -> BrowserError {
        let error = error as NSError
        return .script(error.userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription)
    }

    private func run(_ source: String, in world: WKContentWorld) {
        guard let webView else { return }
        Task { _ = try? await webView.evaluateJavaScript(source, in: nil, contentWorld: world) }
    }

    private func makeWebView() {
        let view = WKWebView(frame: .zero, configuration: BrowserPages.shared.makeConfiguration())
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        #if DEBUG
        view.isInspectable = true
        #endif
        observations = [
            view.observe(\.estimatedProgress) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            view.observe(\.isLoading) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            view.observe(\.title) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            view.observe(\.url) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            view.observe(\.canGoBack) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            view.observe(\.canGoForward) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
        ]
        webView = view
    }

    private func sync() {
        guard let webView else { return }
        if url != webView.url { url = webView.url }
        if title != (webView.title ?? "") { title = webView.title ?? "" }
        if isLoading != webView.isLoading { isLoading = webView.isLoading }
        let newProgress = webView.isLoading ? webView.estimatedProgress : 0
        if abs(progress - newProgress) >= 0.02 || newProgress == 0 { progress = newProgress }
        if canGoBack != webView.canGoBack { canGoBack = webView.canGoBack }
        if canGoForward != webView.canGoForward { canGoForward = webView.canGoForward }
    }

    private func scheduleRetry() {
        retryTask?.cancel()
        retryTask = nil
        guard retriesWhenAvailable, failure?.isRefused == true, webView != nil else { return }
        guard retryAttempt < Self.maximumRetries else {
            retriesWhenAvailable = false
            notice = String(localized: "Stopped retrying after \(Self.maximumRetries) attempts. Start the server, then use Retry.")
            return
        }
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: Self.retryInterval)
            guard !Task.isCancelled, let self else { return }
            retryAttempt += 1
            reload()
        }
    }

    private func cancelRetry() {
        retryTask?.cancel()
        retryTask = nil
    }

    func recordDownload(_ download: WKDownload, destination: URL) {
        downloads[ObjectIdentifier(download)] = (download, destination)
        activeDownloads = downloads.count
    }

    func finishedDownload(_ download: WKDownload) -> URL? {
        defer { activeDownloads = downloads.count }
        return downloads.removeValue(forKey: ObjectIdentifier(download))?.destination
    }

    func wasCancelled(_ download: WKDownload) -> Bool {
        cancelledDownloads.remove(ObjectIdentifier(download)) != nil
    }

    func cancelDownloads() {
        let running = downloads
        downloads.removeAll()
        activeDownloads = 0
        for (id, entry) in running {
            cancelledDownloads.insert(id)
            entry.download.cancel { _ in }
            try? FileManager.default.removeItem(at: entry.destination)
        }
        notice = running.count == 1
            ? String(localized: "Cancelled the download of “\(running.values.first?.destination.lastPathComponent ?? "")”.")
            : String(localized: "Cancelled \(running.count) downloads.")
    }
}

enum BrowserError: LocalizedError {
    case notShown
    case screenshotFailed
    case timedOut(Int)
    case script(String)

    var errorDescription: String? {
        switch self {
        case .notShown: String(localized: "This browser pane isn’t shown. Select its worktree so the page loads, then try again.")
        case .screenshotFailed: String(localized: "The page couldn’t be captured as an image.")
        case .timedOut(let seconds): String(localized: "The page didn’t answer within \(seconds) seconds. It may be busy or stuck: reload it.")
        case .script(let message): String(localized: "The script failed: \(message)")
        }
    }
}

@MainActor private final class OneShot {
    private var isDone = false

    func finish(_ action: () -> Void) {
        guard !isDone else { return }
        isDone = true
        action()
    }
}

@MainActor private final class DesignHandler: NSObject, WKScriptMessageHandler {
    weak var page: BrowserPage?

    init(page: BrowserPage) {
        self.page = page
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        page?.receiveDesignMessage(message.body, isMainFrame: message.frameInfo.isMainFrame)
    }
}
